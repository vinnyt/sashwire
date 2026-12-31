import SashwireCore

// Starts, changes and ends a session's shares, one per window: the window
// each captures and fits to its pane, the task sending its frames, the
// task following the window and the injector posting the CLI's input into
// it. Each share is stopped once, by whoever takes it from `SessionState`.
struct ShareController: Sendable {
    private let connection: any Connection
    private let dependencies: SessionDependencies
    private let state: SessionState
    private let gate: SetupGate
    private let planner: SharePlanner
    private let bringer: WindowBringer

    init(
        connection: any Connection, dependencies: SessionDependencies, state: SessionState,
        gate: SetupGate
    ) {
        self.connection = connection
        self.dependencies = dependencies
        self.state = state
        self.gate = gate
        planner = SharePlanner(dependencies: dependencies, gate: gate)
        bringer = WindowBringer(using: dependencies.bringingHere)
    }

    // Shares the requested window, or throws why not. A session shares any
    // number of windows, one share each: a show of a window it shares is
    // that share's `resize(_:)`. A show of any other window starts its
    // share once its checks pass, and no share stops.
    func show(_ request: PaneSize) async throws(Refusal) {
        guard await state.share(of: request.windowID) == nil else {
            try await resize(request)
            return
        }

        let plan = try await planner.plan(request)
        try await startSharing(plan)
    }

    // Fits the capture and the window to a resized pane: records the pane,
    // wakes the share's tracker, which reads it and the window at once and
    // applies what changed, then fits the window (`WindowFitter`). A pane
    // with no pixels is refused and the capture keeps its configuration. A
    // resize for a window the session doesn't share is ignored: the CLI may
    // have sent it before that window's share ended.
    func resize(_ request: PaneSize) async throws(Refusal) {
        let pane = try SharePlanner.usableSize(of: request)
        guard let share = await state.resize(request.windowID, to: pane) else {
            return
        }

        share.wakeup.signal()
        await share.fitter.fit(to: pane)
    }

    // Stops sharing window `windowID`; any other window is ignored.
    func hide(_ windowID: UInt32) async {
        await stopSharing(.window(windowID))
    }

    // Posts `event` into the window it names, if the session shares it:
    // input for any other window is dropped without a reply. While remote
    // viewing is off, or macOS doesn't let Sashwire control the window's
    // app or the panel it shows, it is refused instead, and the share goes
    // on; while setup isn't finished the share stops. A posted event wakes the
    // share's tracker as it asks (`TrackerWakeup.posted(_:)`). Returns
    // `.ioError` when a refusal can't be sent; nil to go on. The caller
    // awaits each event, so a press waiting for focus holds back the
    // events after it.
    func input(_ event: InputEvent) async -> SessionEnd? {
        let windowID = Self.windowID(of: event)
        guard let share = await state.share(of: windowID) else {
            return nil
        }

        guard dependencies.settings.remoteViewing() == .allowed else {
            return await refuseInput(SessionReplies.remoteViewingOff, by: share)
        }

        guard gate.isFinished else {
            return await stopUnfinished(windowID)
        }

        guard dependencies.permissions.control(of: share.bundleID) == .granted else {
            return await refuseInput(SessionReplies.viewOnly(share.appName), by: share)
        }

        switch await share.input.inject(event) {
        case .posted:
            share.wakeup.posted(event)
            return nil
        case .dropped(.systemPanel):
            return await refuseInput(SessionReplies.panelViewOnly, by: share)
        case .dropped:
            return nil
        }
    }

    // Raises window `windowID` and confirms it focused, as before a key
    // (`InputInjector.raise()`), posting nothing. It acts only under
    // input's gates: if the session shares the window, remote viewing is
    // on, setup is finished and Sashwire may control the window's app.
    // Otherwise it does nothing: unlike input, a raise is never refused
    // and stops no share, and it gets no reply.
    func raise(_ windowID: UInt32) async {
        guard let share = await state.share(of: windowID),
            dependencies.settings.remoteViewing() == .allowed, gate.isFinished,
            dependencies.permissions.control(of: share.bundleID) == .granted
        else {
            return
        }

        _ = await share.input.raise()
    }

    // MARK: - Starting a share

    // Starts capturing the planned window, adds it to the registry and
    // makes it the window's share, with a task sending its frames, one
    // following the window and an injector for its input; then fits the
    // window to the pane. If the session ends meanwhile, or shares the
    // window already, the share stops at once; if the registry stopped it,
    // or remote viewing went off, meanwhile, it stops once installed, and
    // the CLI is told why. Until the share is made, a plan dropped here
    // leaves `BroughtWindows` itself; from then on, the share's stop does.
    private func startSharing(_ plan: SharePlan) async throws(Refusal) {
        let windowID = plan.window.id
        let (sink, events) = FrameSink.make()
        let stream = try await startCapture(plan, sink: sink)

        // A session that ended while the capture started never lists it.
        // One that ends from here on refuses the install below, which
        // removes the share again.
        guard await !state.isEnding else {
            await stream.stop()
            await bringer.leave(plan.target)
            return
        }

        let slot = ShareStopSlot()
        let id = await register(plan.window, stoppedThrough: slot)
        dependencies.log.record(.sharing(windowID: windowID))

        let target = plan.target
        let wakeup = TrackerWakeup()
        let input = InputInjector(
            target: target,
            geometry: ShareGeometry(display: plan.display.frame, config: plan.config),
            dependencies: dependencies.input, permissions: dependencies.permissions)
        let fitter = WindowFitter(
            target: target, display: plan.display, wakeup: wakeup, using: dependencies.fitting)
        let share = ActiveShare(
            id: id, windowID: windowID, appPID: plan.window.appPID,
            bundleID: plan.window.bundleID, appName: plan.window.appName, stream: stream,
            sink: sink, wakeup: wakeup, input: input,
            picture: SharePicture(backdrops: dependencies.backdrops, start: plan.config),
            fitter: fitter, bringer: bringer, pane: plan.pane)
        let refused = await state.install(share) { [self] installed in
            startWorkers(
                for: installed, of: plan.window.appPID, from: plan.config, events: events)
        }
        if let refused {
            await stop(refused)
            return
        }

        // The registry stopped the share while it was being installed.
        if let reply = slot.installed(id) {
            await endShare(id, telling: reply)
            return
        }

        // Remote viewing went off after this show's check, before the
        // registry listed the share, so turning it off didn't stop it.
        if dependencies.settings.remoteViewing() != .allowed {
            await endShare(id, telling: SessionReplies.remoteViewingOff)
            return
        }

        await fitter.fit(to: plan.pane)
    }

    // Starts capturing the planned window into `sink`. When the capture
    // can't start, the window is sent back where the plan brought it from,
    // then the show is refused.
    private func startCapture(_ plan: SharePlan, sink: FrameSink) async throws(Refusal)
        -> any CaptureStream
    {
        do throws(CaptureError) {
            return try await dependencies.capture.start(
                windowID: plan.window.id, config: plan.config, sink: sink)
        } catch {
            await bringer.leave(plan.target)
            throw Refusal(reply: SessionReplies.starting(error, windowID: plan.window.id))
        }
    }

    // Adds `window` to the registry and returns the share's ID. The
    // registry's stopper ends this share only, and tells the CLI why; a
    // stop that comes before the share is installed waits in `slot`.
    private func register(_ window: CatalogWindow, stoppedThrough slot: ShareStopSlot) async
        -> UInt64
    {
        let client = await state.client
        return await dependencies.registry.add(
            appName: window.appName, windowTitle: window.title ?? "", sshClient: client,
            origin: window.place,
            onStop: { [self] reply in
                guard let id = slot.stop(with: reply) else {
                    return
                }

                await endShare(id, telling: reply)
            })
    }

    // The share's work: sending its frames, and following its window,
    // first captured as `config`, of the app with process ID `pid`, and
    // the panel or sheet that has the app's focus.
    private func startWorkers(
        for share: ActiveShare, of pid: Int32, from config: CaptureConfig,
        events: AsyncStream<CaptureEvent>
    ) -> [@Sendable () async -> Void] {
        let tracker = CaptureTracker(
            windowID: share.windowID, reader: dependencies.reader, sleeper: dependencies.sleeper,
            clock: dependencies.input.clock)
        let target = FocusTarget(pid: pid, windowID: share.windowID)
        let focus = dependencies.input.focus
        let frames: @Sendable () async -> Void = {
            await forwardFrames(events, of: share)
        }
        let tracking: @Sendable () async -> Void = { [state] in
            await tracker.run(
                from: config,
                pane: { await state.pane(of: share.id) ?? share.pane },
                panel: { await focus.panel(of: target) },
                apply: { next in await self.reconfigure(share, to: next) },
                sink: share.sink,
                wakes: share.wakeup,
                away: { await self.isAway(share.windowID) }
            )
        }
        return [frames, tracking]
    }

    // MARK: - Running a share

    // Sends the picture of `share`'s frames (`SharePicture`) until its
    // capture ends or the share stops. Each picture's size and
    // configuration go to the share's input first: the CLI maps its
    // pointer into the frames it gets. A frame that can't be sent ends the
    // session.
    private func forwardFrames(_ events: AsyncStream<CaptureEvent>, of share: ActiveShare) async {
        for await event in events {
            switch event {
            case .frame(let captured):
                guard !Task.isCancelled else {
                    return
                }

                guard let picture = await share.picture.picture(of: captured) else {
                    continue
                }

                let frame = picture.frame
                await share.input.noteFrame(
                    width: Int(frame.width), height: Int(frame.height), config: picture.config)
                guard await connection.deliver(.frame(frame)) == .sent else {
                    await state.finish(.ioError)
                    return
                }
            case .ended(let end):
                await endShare(share.id, telling: SessionReplies.ended(end))
                return
            }
        }
    }

    // Stops share `shareID`, whose capture ended on its own or which the
    // Mac stopped, then tells the CLI why with `reply`, about the share's
    // window. Nothing happens if the share was already stopped, so a later
    // share is never touched.
    private func endShare(_ shareID: UInt64, telling reply: ErrorReply) async {
        guard let share = await state.take(.share(shareID)) else {
            return
        }

        await stop(share)
        if await connection.deliver(.error(reply.keyed(.window(share.windowID)))) == .failed {
            await state.finish(.ioError)
        }
    }

    // Releases what `share`'s input holds, then sends `refusal`, about the
    // share's window, unless this run of refusals was already reported.
    // The refused events can't release a key or button themselves, and
    // one left held would make its next press a repeat, posted without a
    // focus check. After the first refusal nothing is held, so releasing
    // again posts nothing. `.ioError` when the refusal can't be sent.
    private func refuseInput(_ refusal: ErrorReply, by share: ActiveShare) async -> SessionEnd? {
        await share.input.releaseHeld()
        guard await share.input.shouldReport() else {
            return nil
        }

        let keyed = Message.error(refusal.keyed(.window(share.windowID)))
        return await connection.deliver(keyed) == .sent ? nil : .ioError
    }

    // Input came for window `windowID` while setup isn't finished: a
    // permission went during the share. Stops the share, which releases
    // every key and button its input holds first, then notes the refusal
    // for setup and sends it, about that window. Input that follows finds
    // no share and is dropped. `.ioError` when the refusal can't be sent.
    private func stopUnfinished(_ windowID: UInt32) async -> SessionEnd? {
        await stopSharing(.window(windowID))
        await gate.noteRefusal()
        let refusal = Message.error(SessionReplies.setupNeeded.keyed(.window(windowID)))
        return await connection.deliver(refusal) == .sent ? nil : .ioError
    }

    private func stopSharing(_ match: ShareMatch) async {
        guard let share = await state.take(match) else {
            return
        }

        await stop(share)
    }

    private func stop(_ share: ActiveShare) async {
        await share.stop(registry: dependencies.registry, log: dependencies.log)
    }

    // The window `event` is for.
    private static func windowID(of event: InputEvent) -> UInt32 {
        switch event {
        case .key(let key):
            key.windowID
        case .mouse(let mouse):
            mouse.windowID
        }
    }
}

// MARK: - Reconfiguring a share

extension ShareController {
    // Captures `share` as `config` from now on, and draws its picture to
    // match; a failure ends the capture. The picture follows first, so no
    // frame of `config` is sent as another's (`SharePicture` tells window
    // frames still in flight by size); but the window's follows a panel's
    // after, so no panel frame is sent as the window's. Input follows once
    // the first picture of `config` is sent (`forwardFrames`). Only the
    // share's tracker calls this.
    private func reconfigure(_ share: ActiveShare, to config: CaptureConfig) async {
        let leavesPanel = config.panel == nil ? await share.picture.showsPanel : false
        if !leavesPanel {
            await share.picture.reconfigure(config)
        }

        do throws(CaptureError) {
            try await share.stream.apply(config)
        } catch {
            share.sink.end(.failed)
            return
        }

        if leavesPanel {
            await share.picture.reconfigure(config)
        }
    }
}

// MARK: - Telling why a window is gone

extension ShareController {
    // Whether window `windowID`, which can't be read on screen, is still
    // there but off screen (the Dock, a hidden app, another Space): the
    // catalog has it, an ordinary window of another app, with a place,
    // whatever its title or size, so an untitled window counts too. One
    // the catalog has on screen, one it doesn't have, or a catalog that
    // fails, counts as closed.
    private func isAway(_ windowID: UInt32) async -> Bool {
        guard let catalog = try? await dependencies.catalog.windows() else {
            return false
        }

        let found = catalog.first { window in
            window.id == windowID
                && CatalogFilter.isOrdinary(window, excludingBundleID: dependencies.ownBundleID)
        }
        return found?.place != nil
    }
}
