import AppKit
import SashwireAppCore
import SashwireCore
import SashwireMac

/// Sashwire.app's wiring: the menu bar item and its actions, the server on
/// Sashwire's socket with the macOS adapters behind it, setup, updates and
/// the About window. `InstallLocationCheck`, `AppServer`,
/// `SetupCoordinator`, `MenuActions`, `UpdateGate`, `UpdatePrompts`,
/// `UpdateWindowWait` and `AboutController` decide; this only connects
/// the parts and acts on the claim's outcome.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    // Nothing here may start work: the install-location check runs first,
    // in `applicationDidFinishLaunching`.
    private static let permissions = ScreenRecordingPermission()

    // Where the "Allow remote viewing" switch is kept across launches:
    // `sharingSwitch` reads it once and stores each change.
    private static let sharingSettings = DefaultsSharingSettings()

    private lazy var menu = StatusMenu(
        permissions: Self.permissions,
        input: InputSupport.current,
        remoteViewing: sharingSwitch.remoteViewing,
        loginItem: loginItems.status,
        updates: { [weak self] in
            self?.updates.isAvailable == true ? .available : .unavailable
        },
        waitingUpdate: { [weak self] in
            self?.updatePrompts.waitingVersion
        },
        onSetUp: { [weak self] in
            Task { await self?.setup.openFromMenu() }
        },
        onOpen: { [weak self] in
            Task { await self?.setup.menuOpened() }
        },
        onAction: { [weak self] action in
            self?.perform(action)
        })

    // Built on first use, which comes only after the socket claim: from
    // `claimed(_:)`, the menu, a session's refusal, or opening Sashwire
    // again. A second copy that quits at once never builds the window or
    // the drag helper. Its command-line tool step uses the menu item's
    // installer.
    private lazy var setup = SetupCoordinator(
        dependencies: Self.setupDependencies(installer: toolInstaller))

    // The About window, which reads the version and the licenses from
    // the running bundle, and the login item's and setup's memories as
    // signs of an earlier run. Built at the claim, which fills in its
    // memory; its window is built on the first open.
    private static let bundle = MainBundleReader()
    private lazy var about = AboutController(
        dependencies: AboutDependencies(
            version: Self.bundle, resources: Self.bundle, memory: DefaultsAboutMemory(),
            loginItem: DefaultsLoginItemMemory(), setup: DefaultsSetupMemory(),
            links: WorkspaceLinkOpener(),
            makeWindow: { AboutWindowController() }))

    private var server: AppServer?

    // Each change to the registry's shares only signals here;
    // `followShares()` reads them.
    private let (shareChanges, shareChanged) = AsyncStream.makeStream(
        of: Void.self, bufferingPolicy: .bufferingNewest(1))

    // Every session's share: the menu shows them and stops them all, the
    // keeper follows them, and the switch stops them when turned off.
    private lazy var registry = ShareRegistry { [shareChanged] _ in shareChanged.yield() }

    // Turns remote viewing on and off over the registry. Made at launch,
    // for the sessions, which read it rather than the defaults.
    private lazy var sharingSwitch = SharingSwitch(
        store: Self.sharingSettings, registry: registry)

    // Holds the display awake while anything is shared, following the
    // registry's changes.
    private let keeper = AwakeKeeper(blocker: PowerAssertionBlocker())

    // The screens' scales, which sessions read without the main actor:
    // the install's password prompt holds the main thread while it is up.
    private let screenScales = ScreenScaleCache()
    private lazy var screenWatcher = ScreenScaleWatcher(cache: screenScales)

    // Opens Sashwire at login: registered on the first launch that claims
    // the socket, then turned on and off from the menu.
    private let loginItems = LoginItemController(
        service: MainAppLoginItem(), memory: DefaultsLoginItemMemory())

    // Links /usr/local/bin/sashwire to the helper inside the running
    // bundle, wherever that is; built when the person first chooses it in
    // the menu, or when setup is built.
    private lazy var toolInstaller = ToolInstaller(
        helper: Bundle.main.bundlePath + BundleLayout.helperPath,
        inspector: FileToolPathInspector(),
        runner: AppleScriptRunner(),
        presenter: ToolInstallAlert())

    // Lets an update install only while no CLI is connected; the server's
    // sessions report each new count.
    private let updateGate = UpdateGate()

    // Whether Sparkle shows its window for an update, and the update
    // waiting in the menu. Remind Me Later is kept in the defaults, so it
    // holds across relaunches.
    private lazy var updatePrompts = UpdatePrompts(
        memory: DefaultsUpdateReminderMemory(), now: { Date() })

    // Sparkle, in a build with a feed. Built on first use, after the
    // socket claim, like `setup`.
    private lazy var updates = makeUpdates()

    // Asks Sparkle for a background check every 5 minutes, from the claim
    // until the app quits.
    private var updateChecks: Task<Void, Never>?

    // Set when another Sashwire.app serves the socket: this copy quits at
    // once, having started nothing that needs stopping.
    private var quitsAtOnce = false

    // Set once the claim let this copy stay and the menu bar item is in:
    // only then may opening Sashwire again build setup.
    private var stays = false

    // Checks where this copy runs from before anything else starts: a
    // copy macOS translocated, or one on a disk image, asks to be moved to
    // Applications and quits. Only then does `start()` run.
    func applicationDidFinishLaunching(_ notification: Notification) {
        let check = InstallLocationCheck(
            bundle: Bundle.main.bundlePath, homeDirectory: NSHomeDirectory(),
            inspector: FileToolPathInspector(), prompt: MoveAlert(), log: OSLogSessionLog())
        check.launch { start() }
    }

    // Claims the socket first: a second copy quits before it shows a menu
    // bar item or builds setup.
    private func start() {
        followShares()
        // Filled before the server starts, so no session reads it empty.
        screenWatcher.start()
        // Runs under the activity's lock, on a session's thread: the gate
        // only starts a task there (see `UpdateInstaller`).
        let activity = SessionActivity { [updateGate] count in
            updateGate.sessionsChanged(to: count)
        }
        let server = AppServer(
            dependencies: dependencies(registry: registry),
            serverPolicy: ServerPolicy(ownerUID: getuid()),
            activity: activity)
        self.server = server
        server.start(using: UnixSocketBinder()) { [weak self] claim in
            await self?.claimed(claim)
        }
    }

    // Releases the display first, for good, and ends the update checks.
    // Then lets the server finish the claim, close the socket and end
    // every session, waiting at most `AppServer.stopLimit`, before the app
    // exits.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        keeper.stop()
        updateChecks?.cancel()
        guard let server, !quitsAtOnce else {
            return .terminateNow
        }

        Task {
            await server.stop()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    // Opening Sashwire again while it runs (Finder, Spotlight, `open -a
    // Sashwire`) brings the setup window forward: its Ready step says
    // where the menu bar icon is, which the notch or a full menu bar can
    // hide. Before the claim, or in a copy that quits at once, it does
    // nothing. AppKit does nothing more either way.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool)
        -> Bool
    {
        if stays {
            Task { await setup.openedAgain() }
        }

        return false
    }

    // Acts on what claiming the socket found.
    private func claimed(_ claim: SocketClaim) {
        if case .anotherSashwireRunning = claim {
            quitsAtOnce = true
            NSApp.terminate(nil)
            return
        }

        menu.install()
        stays = true

        // Past the second copy's quit: only the copy that stays registers
        // and checks for updates. About reads the login item's offer and
        // setup's record as signs of an earlier run, so it goes before a
        // first launch makes the offer or opens setup.
        about.launched()
        loginItems.launched()
        updates.start()
        let checker = UpdateChecker(updates: updates, sleeper: ClockSleeper())
        updateChecks = Task { await checker.run() }

        // Setup opens its window, without focus, if it has anything to ask.
        Task { await setup.launched() }

        switch claim {
        case .heldByOtherProgram:
            menu.showSocketLine(MenuText.socketHeldLine)
        case .setupFailed:
            menu.showSocketLine(MenuText.socketFailedLine)
        case .claimed, .anotherSashwireRunning:
            break
        }
    }

    // Has the keeper follow the registry's changes and the menu show them,
    // in order. Each change only signals; the one task below reads the
    // registry's current shares, so neither ever acts on an older state
    // than one before it.
    private func followShares() {
        Task { [shareChanges, registry, menu, keeper] in
            for await _ in shareChanges {
                let shares = await registry.current()
                keeper.sharesChanged(count: shares.count)
                menu.show(shares: shares)
            }
        }
    }

    // Does what the person chose in the menu. Stopping waits for each
    // CLI's reply, which a CLI that stopped reading can hold up, so Stop
    // all sharing and the switch run in detached tasks, off the main
    // actor.
    private func perform(_ action: MenuAction) {
        switch action {
        case .stopAllSharing:
            Task.detached { [registry] in await registry.stopAll(.stoppedAtMac) }
        case .allowRemoteViewing:
            let turned: RemoteViewing =
                sharingSwitch.remoteViewing() == .allowed ? .disallowed : .allowed
            Task.detached { [sharingSwitch] in await sharingSwitch.set(turned) }
        case .openAtLogin:
            loginItems.toggle()
        case .installCommandLineTool:
            toolInstaller.install()
        case .installUpdate, .checkForUpdates:
            updates.checkForUpdates()
        case .showAbout:
            about.open()
        }
    }

    // Before Sparkle relaunches the app, the server stops, so a CLI
    // connecting in the gap is ended cleanly rather than cut off. If the
    // update then fails, Sashwire reopens to serve again. A scheduled
    // update's window waits until nobody is typing.
    private func makeUpdates() -> SparkleUpdates {
        let installer = UpdateInstaller(
            gate: updateGate, relauncher: ProcessRelauncher(), host: MacHostFacts.read()
        ) { [weak self] in
            await self?.server?.stop()
        }
        let wait = UpdateWindowWait(
            prompts: updatePrompts, idle: EventSourceIdleTime(), sleeper: ClockSleeper())
        return SparkleUpdates(installer: installer, prompts: updatePrompts, wait: wait)
    }

    // The macOS adapters every session uses. One Accessibility adapter
    // reads where windows off screen are and brings them here.
    private func dependencies(registry: ShareRegistry) -> SessionDependencies {
        let places = AXWindowPlaces()
        return SessionDependencies(
            catalog: ScreenCaptureCatalog(),
            reader: SCWindowReader(scales: screenScales),
            resizer: AXWindowResizer(),
            capture: ScreenCaptureService(),
            backdrops: CoreImageBackdrops(),
            permissions: Self.permissions,
            settings: sharingSwitch,
            registry: registry,
            log: SessionEventRelay(
                log: OSLogSessionLog(),
                onPermissionMissing: { [weak self] kind in
                    Task { @MainActor in await self?.setup.requestNeeded(kind) }
                }),
            policy: PeerPolicy(ownerUID: getuid()),
            ownBundleID: CodeRequirements.appIdentifier,
            sleeper: ClockSleeper(),
            input: InputDependencies(
                poster: CGEventPoster(), focus: AXWindowFocus(), sleeper: ClockSleeper(),
                clock: SystemInputClock()),
            launching: LaunchDependencies(
                scanner: FolderAppScanner(), launcher: WorkspaceAppLauncher()),
            places: places,
            bringing: places)
    }

    // The macOS adapters setup uses, and `installer` for its command-line
    // tool step.
    private static func setupDependencies(installer: ToolInstaller) -> SetupDependencies {
        SetupDependencies(
            permissions: permissions,
            settings: WorkspaceSettingsOpener(),
            asking: ScreenRecordingRequest(),
            settingsWindows: SettingsWindowFinder(),
            remoteLogin: NetworkRemoteLoginProbe(),
            memory: DefaultsSetupMemory(),
            relauncher: ProcessRelauncher(),
            window: SetupWindowController(),
            helper: DragHelperPanel(bundleURL: Bundle.main.bundleURL),
            pointing: RowPointing(
                rows: SettingsRowFinder(), ring: RowRingPanel(), sleeper: ClockSleeper()),
            sleeper: ClockSleeper(),
            host: MacHostFacts.read(),
            input: InputSupport.current,
            tool: installer)
    }
}
