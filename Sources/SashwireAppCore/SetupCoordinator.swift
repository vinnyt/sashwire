import SashwireCore

/// Opens the setup window when setup has something to ask, and carries
/// out the person's choices in it.
///
/// Every way in names why setup is asked to open, reads the permissions,
/// and lets `SetupRules` decide whether and how the window opens. The
/// first open probes Remote Login before it shows anything, so the first
/// page is already right. While the window is open, the coordinator reads
/// the permissions again and again and shows what changed. A
/// permission the person was sent to grant is announced once it is on.
@MainActor
public final class SetupCoordinator {
    private let dependencies: SetupDependencies
    private let visit: SettingsVisit
    private let remoteLogin: RemoteLoginTracker

    // What setup remembers between launches, as last saved.
    private var record: SetupRecord

    // The permissions as last read; nil until the first reading.
    private var last: PermissionSnapshot?

    private var history = ScreenRecordingHistory.grantedThroughout

    // Permissions whose System Settings page was opened in this run.
    private var settingsOpened: Set<PermissionKind> = []

    // The page on screen, settled: a burst plays once, so a redraw of the
    // same page doesn't replay it. Nil while the window is closed.
    private var page: SetupPage?

    // The permissions just turned on that the window announces.
    private var notice = GrantNotice.empty

    // Set once the relaunch command started: Sashwire is quitting.
    private var relaunching = false

    // The poll while the window is open; nil while it is closed, and once
    // Sashwire quits to reopen.
    private var polling: Task<Void, Never>?

    /// A coordinator over `dependencies`, starting from the record they
    /// remember.
    public init(dependencies: SetupDependencies) {
        self.dependencies = dependencies
        visit = SettingsVisit(dependencies: dependencies)
        remoteLogin = RemoteLoginTracker(probing: dependencies.remoteLogin)
        record = dependencies.memory.load()
    }

    // A coordinator that goes away stops its poll.
    deinit {
        polling?.cancel()
    }

    /// Sashwire.app started, by itself or from the CLI: the window opens,
    /// without focus, when setup is unfinished, a permission is missing, or
    /// one the person was sent to grant is now on, which it announces. If
    /// that is Screen Recording, it comes back on its step, then moves on.
    public func launched() async {
        let permissions = read()
        let trigger: SetupTrigger = announce(permissions).isEmpty ? .launch : .granted
        notice = notice.heldAtLaunch
        await open(for: trigger, permissions: permissions)
    }

    /// The person chose "Set Up Sashwire…" or a ✗ in the menu: the window
    /// opens focused, and "Not now" and "Skip" are forgotten.
    public func openFromMenu() async {
        await open(for: .menu, permissions: read())
    }

    /// Sashwire.app was opened again while it runs, from Finder, Spotlight
    /// or `open`: the window comes to the front, without focus, whatever
    /// setup has to ask, and "Not now" and "Skip" stand. Once setup is
    /// done it shows Ready, which says where the menu bar icon is, for
    /// when the notch or a full menu bar hides it.
    public func openedAgain() async {
        await open(for: .openedAgain, permissions: read())
    }

    /// A session's request was refused for `kind`: the window comes to the
    /// front without focus.
    public func requestNeeded(_ kind: PermissionKind) async {
        // A refusal shows Screen Recording missing in this run, even when
        // it reads granted: the grant then needs a reopen.
        if kind == .screenRecording {
            history = .missingThisRun
        }

        await open(for: .request(kind), permissions: read())
    }

    /// The person opened Sashwire's menu: the window comes to the front,
    /// without focus, if a permission the person was sent to grant is now
    /// on, which it announces, or if one granted at the last reading is
    /// missing now. Accessibility counts only once Sashwire has input, and
    /// a missing one not after "Not now".
    public func menuOpened() async {
        let previous = last
        let permissions = read()
        if !announce(permissions).isEmpty {
            await open(for: .granted, permissions: permissions)
            return
        }

        guard let previous else {
            return
        }

        let lost = SetupRules.revoked(
            from: previous, to: permissions, record: record, input: dependencies.input)
        guard lost != nil else {
            return
        }

        await open(for: .revoked, permissions: permissions)
    }

    // MARK: - Opening

    private var shown: SetupStep? {
        page?.current
    }

    // How long to wait for the next poll.
    private var interval: Duration {
        SetupPolling.interval(on: shown, notice: notice)
    }

    // Updates the record for `trigger`, then opens the window, or brings
    // it to the front, as the rules say.
    private func open(for trigger: SetupTrigger, permissions: PermissionSnapshot) async {
        let input = dependencies.input
        remember(SetupRules.record(record, after: trigger, input: input))
        let focus = SetupRules.focus(
            for: trigger, permissions: permissions, record: record, input: input,
            tool: SetupRules.tool(dependencies.tool.step()))
        guard let focus else {
            return
        }

        if shown == nil {
            await remoteLogin.probeIfNeeded(record: record)
        }

        // Another open may have shown the window during the probe; the
        // first to get here opens it and starts the one poll.
        let opening = shown == nil
        if opening {
            update { $0.progress = .inProgress }
        }

        // The latest reading: another way in may have read the permissions
        // during the probe. A new step ends the old step's trip to System
        // Settings.
        let newPage = makePage(last ?? permissions)
        present(newPage, focus: focus)
        visit.follow(current: newPage.current)
        if opening {
            startPolling()
        }
    }

    // Reads both permissions. Each reading is remembered, and a missing
    // Screen Recording marks this run.
    private func read() -> PermissionSnapshot {
        let reader = dependencies.permissions
        let permissions = PermissionSnapshot(
            screenRecording: reader.screenRecording(), reach: reader.reach())
        last = permissions
        history = SetupRules.history(history, after: permissions.screenRecording)
        return permissions
    }

    // Announces the awaited permissions now in effect: they leave the
    // record's awaiting set and become the notice. Returns them; when
    // there are none, the notice stays as it is.
    @discardableResult
    private func announce(_ permissions: PermissionSnapshot) -> Set<PermissionKind> {
        let granted = SetupRules.grantsInEffect(
            awaiting: record.awaiting,
            screenRecording: SetupRules.screenRecording(
                permissions.screenRecording, history: history),
            accessibility: permissions.reach.settled(record.deferred),
            input: dependencies.input
        )
        guard !granted.isEmpty else {
            return []
        }

        update { $0.awaiting.subtract(granted) }
        notice = GrantNotice(kinds: granted, step: nil)
        return granted
    }

    // Saves `updated` if it differs from the record.
    private func remember(_ updated: SetupRecord) {
        guard updated != record else {
            return
        }

        record = updated
        dependencies.memory.save(updated)
    }

    // Saves the record as `change` leaves it, if that differs.
    private func update(_ change: (inout SetupRecord) -> Void) {
        var updated = record
        change(&updated)
        remember(updated)
    }

    // MARK: - Drawing

    // The page for the facts as they are now. The notice is tied to the
    // step it first shows with, and goes once another step is current.
    private func makePage(_ permissions: PermissionSnapshot) -> SetupPage {
        let facts = SetupFacts(
            screenRecording: SetupRules.screenRecording(
                permissions.screenRecording, history: history),
            reach: permissions.reach,
            input: dependencies.input,
            deferred: record.deferred,
            remoteLogin: remoteLogin.state,
            commandLineTool: SetupRules.tool(dependencies.tool.step()),
            settingsOpened: settingsOpened,
            notice: notice,
            host: dependencies.host
        )
        let newPage = SetupSteps.page(for: facts)
        notice = notice.shown(on: newPage.current)
        return newPage
    }

    private func present(_ newPage: SetupPage, focus: SetupFocus) {
        page = newPage.settled
        dependencies.window.present(newPage, focus: focus) { [weak self] event in
            self?.handle(event)
        }
    }

    // Shows what changed: a new current step comes to the front, without
    // focus; other changes update the window in place. A trip to System
    // Settings goes on either way.
    private func redraw(_ permissions: PermissionSnapshot) {
        let newPage = makePage(permissions)
        if newPage.current != shown {
            present(newPage, focus: .front)
        } else if newPage != page {
            page = newPage.settled
            dependencies.window.update(newPage)
        }

        visit.follow(current: newPage.current)
    }
}

// MARK: - Polling

extension SetupCoordinator {
    // Reads the permissions, as often as `SetupPolling` says, until the
    // poll is cancelled or the coordinator is gone: the task holds it only
    // during a tick. Starts none if one runs, which backs up `open`'s
    // second look at the window after its probe.
    private func startPolling() {
        guard polling == nil else {
            return
        }

        let sleeper = dependencies.sleeper
        let first = interval
        polling = Task { [weak self] in
            var wait = first
            while await SetupPolling.due(after: wait, on: sleeper), let self {
                wait = await self.tick()
            }
        }
    }

    // One poll: reads the permissions, probes Remote Login while it needs
    // it, announces awaited grants now in effect, and shows what changed.
    // A window closed during the probe cancelled this poll (one opened
    // again meanwhile has its own): it draws nothing, and its next sleep
    // ends it. Returns how long to wait for the next poll.
    private func tick() async -> Duration {
        let permissions = read()
        await remoteLogin.probeIfNeeded(record: record)
        guard !Task.isCancelled else {
            return interval
        }

        let latest = last ?? permissions
        notice = notice.released
        announce(latest)
        redraw(latest)
        return interval
    }

    // Stops the poll, if one runs.
    private func stopPolling() {
        polling?.cancel()
        polling = nil
    }
}

// MARK: - The person's choices

extension SetupCoordinator {
    // Carries out `event`. Events from a closed window, or while Sashwire
    // quits to reopen, are stale: quitting closes the window, and that
    // must not end setup.
    private func handle(_ event: SetupWindowEvent) {
        guard !relaunching, let current = shown, let permissions = last else {
            return
        }

        // Any press ends the notice, as closing the window does.
        notice = .empty
        switch event {
        case .chose(.openSettings(let pane)):
            openSettings(pane, for: current, permissions: permissions)
        case .chose(.reopen):
            reopen()
        case .chose(.notNow):
            putOff(.accessibility, permissions: permissions)
        case .chose(.useChosenApps):
            putOff(.fullAccess, permissions: permissions)
        case .chose(.skip):
            putOff(SetupSteps.skipped(on: current), permissions: permissions)
        case .chose(.installTool):
            // The menu item's installer asks for the password and says how
            // it went; the redraw reads the link again.
            dependencies.tool.install()
            redraw(permissions)
        case .chose(.done):
            dependencies.window.close()
            finish()
        case .closed:
            remember(SetupRules.record(record, closedOn: current))
            finish()
        }
    }

    // Starts the trip to `pane` for `step`; a permission's grant is then
    // awaited, to announce it once it is on. Without input, Accessibility's
    // pane doesn't open.
    private func openSettings(
        _ pane: SettingsPane, for step: SetupStep, permissions: PermissionSnapshot
    ) {
        guard pane.permission != .accessibility || dependencies.input == .available else {
            return
        }

        if let kind = pane.permission {
            settingsOpened.insert(kind)
            update { $0.awaiting.insert(kind) }
        }

        redraw(permissions)
        visit.start(pane, for: step)
    }

    // Starts the command that opens Sashwire again once this copy has
    // exited, then stops polling and quits. Setup stays in progress, so
    // the new copy opens the window again. When the command can't start,
    // Sashwire keeps running and the window stays, so the person can try
    // again.
    private func reopen() {
        let host = dependencies.host
        let command = RelaunchPlan.command(processID: host.processID, bundlePath: host.bundlePath)
        guard let command else {
            return
        }

        do {
            try dependencies.relauncher.spawn(command)
        } catch {
            return
        }

        relaunching = true
        stopPolling()
        dependencies.relauncher.quit()
    }

    private func putOff(_ step: DeferrableStep, permissions: PermissionSnapshot) {
        update { $0.deferred.insert(step) }
        redraw(permissions)
    }

    // The window closed: setup is no longer under way.
    private func finish() {
        page = nil
        stopPolling()
        visit.end()
        update { $0.progress = .idle }
    }
}
