import SashwireCore

// A share that passed the checks: the window, how to capture it, the
// display it is captured on and the pane.
private struct SharePlan {
    let window: CatalogWindow
    let config: CaptureConfig
    let display: DisplayInfo
    let pane: PixelSize
}

// Starts, changes and ends a session's share: the window it captures and
// fits to the pane, the task sending its frames, the task following the
// window and the injector posting the CLI's input into it. Each share is
// stopped once, by whoever takes it from `SessionState`.
struct ShareController: Sendable {
    private let connection: any Connection
    private let dependencies: SessionDependencies
    private let state: SessionState
    private let gate: SetupGate

    init(
        connection: any Connection, dependencies: SessionDependencies, state: SessionState,
        gate: SetupGate
    ) {
        self.connection = connection
        self.dependencies = dependencies
        self.state = state
        self.gate = gate
    }

    // Shares the requested window, replacing any share, or throws why not.
    // A show that fails its checks leaves a running share as it is; once
    // they pass, the running share stops before the new capture starts, so
    // two never run at once.
    func show(_ request: PaneSize) async throws(Refusal) {
        let plan = try await plan(request)
        await stopSharing(.any)
        try await startSharing(plan)
    }

    // Fits the capture and the window to a resized pane: records the pane,
    // wakes the share's tracker, which reads it and the window at once and
    // applies what changed, then fits the window (`WindowFitter`). A pane
    // with no pixels is refused and the capture keeps its configuration. A
    // resize for a window other than the shared one is ignored: the CLI may
    // have sent it before its `show` of another window arrived.
    func resize(_ request: PaneSize) async throws(Refusal) {
        let pane = try Self.usableSize(of: request)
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

    // Posts `event` into the shared window, if it is that window's: input
    // for any other window is dropped without a reply. While remote
    // viewing is off it is refused instead, and the share goes on; while
    // setup isn't finished the share stops. A posted event wakes the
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
            return await refuseInput(SessionReplies.remoteViewingOff, by: share.input)
        }

        guard gate.isFinished else {
            return await stopUnfinished(windowID)
        }

        let result = await share.input.inject(event)
        if result == .posted {
            share.wakeup.posted(event)
        }
        return nil
    }

    // MARK: - Starting a share

    // The share `request` asks for, once every check passes.
    private func plan(_ request: PaneSize) async throws(Refusal) -> SharePlan {
        let pane = try Self.usableSize(of: request)
        guard dependencies.settings.remoteViewing() == .allowed else {
            throw Refusal(reply: SessionReplies.remoteViewingOff)
        }

        try gate.require()
        let window = try await listedWindow(request.windowID)
        let placed = try await placement(of: window.id, in: pane)
        return SharePlan(window: window, config: placed.config, display: placed.display, pane: pane)
    }

    // Window `windowID`, if `CatalogFilter` would list it.
    private func listedWindow(_ windowID: UInt32) async throws(Refusal) -> CatalogWindow {
        let catalog: [CatalogWindow]
        do throws(CatalogError) {
            catalog = try await dependencies.catalog.windows()
        } catch {
            throw Refusal(reply: SessionReplies.listing(error))
        }

        let ownBundleID = dependencies.ownBundleID
        guard
            let window = CatalogFilter.window(windowID, in: catalog, excludingBundleID: ownBundleID)
        else {
            throw Refusal(reply: SessionReplies.noSuchWindow(windowID))
        }

        return window
    }

    // How to capture window `windowID` where it is now into `pane`, and
    // the display it is captured on.
    private func placement(of windowID: UInt32, in pane: PixelSize) async throws(Refusal)
        -> (config: CaptureConfig, display: DisplayInfo)
    {
        let snapshot: WindowSnapshot?
        do throws(CatalogError) {
            snapshot = try await dependencies.reader.snapshot(windowID: windowID)
        } catch {
            throw Refusal(reply: SessionReplies.placing(error))
        }

        guard let snapshot,
            let config = CaptureGeometry.configuration(
                window: snapshot.frame, displays: snapshot.displays, pane: pane),
            let display = snapshot.displays.first(where: { $0.id == config.displayID })
        else {
            throw Refusal(reply: SessionReplies.noSuchWindow(windowID))
        }

        return (config, display)
    }

    // Starts capturing the planned window, adds it to the registry and
    // makes it the share, with a task sending its frames, one following
    // the window and an injector for its input; then fits the window to
    // the pane. If the session ends meanwhile, the share stops at once; if
    // the registry stopped it, or remote viewing went off, meanwhile, it
    // stops once installed, and the CLI is told why.
    private func startSharing(_ plan: SharePlan) async throws(Refusal) {
        let windowID = plan.window.id
        let (sink, events) = FrameSink.make()
        let stream: any CaptureStream
        do throws(CaptureError) {
            stream = try await dependencies.capture.start(
                windowID: windowID, config: plan.config, sink: sink)
        } catch {
            throw Refusal(reply: SessionReplies.starting(error, windowID: windowID))
        }

        // A session that ended while the capture started never lists it.
        // One that ends from here on refuses the install below, which
        // removes the share again.
        guard await !state.isEnding else {
            await stream.stop()
            return
        }

        let slot = ShareStopSlot()
        let id = await register(plan.window, stoppedThrough: slot)
        dependencies.log.record(.sharing(windowID: windowID))

        let target = FocusTarget(pid: plan.window.appPID, windowID: windowID)
        let wakeup = TrackerWakeup()
        let input = InputInjector(
            target: target,
            geometry: ShareGeometry(display: plan.display.frame, config: plan.config),
            dependencies: dependencies.input)
        let fitter = WindowFitter(
            target: target, display: plan.display, resizer: dependencies.resizer, wakeup: wakeup)
        let share = ActiveShare(
            id: id, windowID: windowID, stream: stream, sink: sink, wakeup: wakeup, input: input,
            picture: SharePicture(backdrops: dependencies.backdrops, start: plan.config),
            fitter: fitter, pane: plan.pane)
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

    // Adds `window` to the registry and returns the share's ID. The
    // registry's stopper ends this share only, and tells the CLI why; a
    // stop that comes before the share is installed waits in `slot`.
    private func register(_ window: CatalogWindow, stoppedThrough slot: ShareStopSlot) async
        -> UInt64
    {
        let client = await state.client
        return await dependencies.registry.add(
            appName: window.appName, windowTitle: window.title ?? "", sshClient: client,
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
                wakes: share.wakeup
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
    // Mac stopped, then tells the CLI why with `reply`. Nothing happens if
    // the share was already stopped, so a later share is never touched.
    private func endShare(_ shareID: UInt64, telling reply: ErrorReply) async {
        guard let share = await state.take(.share(shareID)) else {
            return
        }

        await stop(share)
        if await connection.deliver(.error(reply)) == .failed {
            await state.finish(.ioError)
        }
    }

    // Releases what `injector` holds, then sends `refusal` unless this run
    // of refusals was already reported. The refused events can't release
    // a key or button themselves, and one left held would make its next
    // press a repeat, posted without a focus check. After the first
    // refusal nothing is held, so releasing again posts nothing.
    // `.ioError` when the refusal can't be sent.
    private func refuseInput(_ refusal: ErrorReply, by injector: InputInjector) async
        -> SessionEnd?
    {
        await injector.releaseHeld()
        guard await injector.shouldReport() else {
            return nil
        }

        return await connection.deliver(.error(refusal)) == .sent ? nil : .ioError
    }

    // Input came for window `windowID` while setup isn't finished: a
    // permission went during the share. Stops the share, which releases
    // every key and button its input holds first, then notes the refusal
    // for setup and sends it. Input that follows finds no share and is
    // dropped. `.ioError` when the refusal can't be sent.
    private func stopUnfinished(_ windowID: UInt32) async -> SessionEnd? {
        await stopSharing(.window(windowID))
        await gate.noteRefusal()
        let refusal = Message.error(SessionReplies.setupNeeded)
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

    // The size of `pane`, which must have pixels. A side beyond the largest
    // frame counts as the largest frame: capture never upscales, so the
    // frame is the same, and the geometry gets a size it accepts.
    private static func usableSize(of pane: PaneSize) throws(Refusal) -> PixelSize {
        guard pane.pixelWidth > 0, pane.pixelHeight > 0 else {
            throw Refusal(reply: SessionReplies.emptyPane)
        }

        let largest = WireLimits.maxFrameDimension
        return PixelSize(
            width: min(Int(pane.pixelWidth), largest), height: min(Int(pane.pixelHeight), largest))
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
