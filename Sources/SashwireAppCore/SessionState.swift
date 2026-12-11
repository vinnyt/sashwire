import SashwireCore

// What an `AppSession` changes while it runs. The session's tasks (the
// request loop, each share's frame and tracking tasks, a launch, and
// cancellation) race to stop the share and to end the session, so every
// change here is atomic: whoever takes the share from `SessionState` stops
// it, and no one else; the first `finish(_:)` tears the session down and
// every other waits for it.

// A window being shared, and the tasks that serve it.
struct ActiveShare: Sendable {
    // The share's ID in the registry, which also names it in the session.
    let id: UInt64

    let windowID: UInt32
    let stream: any CaptureStream
    let sink: FrameSink

    // Wakes the share's tracker, which alone reconfigures the capture.
    let wakeup: TrackerWakeup

    // Posts the CLI's input into the window.
    let input: InputInjector

    // Makes the picture sent from the captured frames.
    let picture: SharePicture

    // Fits the window to the pane, and puts it back.
    let fitter: WindowFitter

    // The pane the CLI shows the window in.
    var pane: PixelSize

    // Send the frames and follow the window; set when installed.
    var workers: [Task<Void, Never>] = []

    // Ends fitting the window to the pane first, so nothing fits it while
    // the share stops. Then releases every key and button the share's
    // input holds, stops the tasks and the capture, puts the window back
    // as it was before it was fitted, removes the registry entry and logs
    // it. Only whoever took the share from `SessionState` calls this.
    func stop(registry: ShareRegistry, log: any SessionLog) async {
        await fitter.end()
        await input.stop()
        for worker in workers {
            worker.cancel()
        }
        await stream.stop()
        await fitter.restore()
        await registry.remove(id)
        log.record(.stoppedSharing(windowID: windowID))
    }
}

// Which share `SessionState.take(_:)` takes.
enum ShareMatch: Sendable {
    // Whichever is shared.
    case any

    // The share with this ID.
    case share(UInt64)

    // The share of this window.
    case window(UInt32)
}

// Whether `SessionState.startLaunch(_:)` started the launch.
enum LaunchStart: Sendable {
    // It runs as a session task.
    case started

    // Another launch is still running.
    case busy

    // The session is ending: nothing starts.
    case ending
}

// The client label, the share, the run of refusals and how the session
// ends.
actor SessionState {
    private let connection: any Connection
    private let registry: ShareRegistry
    private let log: any SessionLog
    private var share: ActiveShare?

    // Every share and launch task still running, by key, so the session
    // can wait for them. Each lets go of itself as it returns, so shares
    // and launches that come and go leave none behind.
    private var workers: [Int: Task<Void, Never>] = [:]
    private var lastWorkerKey = 0

    // The launch running now, if any; also among `workers`.
    private var launch: Task<Void, Never>?

    // The session's teardown, once it is ending.
    private var teardown: Task<Void, Never>?

    // Whether a refusal for a missing permission was logged since the
    // last request that succeeded.
    private var missingNoticed = false

    // Where the CLI's SSH session comes from: as the session process's
    // connection showed it when the peer was checked, or else as the CLI
    // said, which its user can set. Display only.
    private var verifiedClient: SessionClient?
    private var reportedClient: String?

    init(connection: any Connection, registry: ShareRegistry, log: any SessionLog) {
        self.connection = connection
        self.registry = registry
        self.log = log
    }

    // How many share and launch tasks are still running.
    var workerCount: Int {
        workers.count
    }

    // Whether the session is ending: its teardown has started.
    var isEnding: Bool {
        teardown != nil
    }

    // The client a share is labelled with: the verified one if there is
    // one, whatever the CLI reports.
    var client: ShareClient {
        verifiedClient.map(ShareClient.verified) ?? .reported(reportedClient)
    }

    func setVerifiedClient(_ client: SessionClient?) {
        verifiedClient = client
    }

    func setReportedClient(_ label: String?) {
        reportedClient = label
    }

    // True for the first refusal for a missing permission since the last
    // request that succeeded, which is then the one claimed; false for
    // every later one until `requestSucceeded()`.
    func claimMissingNotice() -> Bool {
        guard !missingNoticed else {
            return false
        }

        missingNoticed = true
        return true
    }

    // A request succeeded: the next refusal for a missing permission
    // starts a new run.
    func requestSucceeded() {
        missingNoticed = false
    }

    // Makes `share` the share and starts, as its tasks, the work
    // `startWorkers` gives. Once the session is ending nothing starts:
    // `share` comes back for the caller to stop.
    func install(
        _ share: ActiveShare,
        startWorkers: @Sendable (ActiveShare) -> [@Sendable () async -> Void]
    ) -> ActiveShare? {
        guard teardown == nil else {
            return share
        }

        var installed = share
        installed.workers = startWorkers(share).map(start)
        self.share = installed
        return nil
    }

    // Starts `work`, a launch, as a session task, unless another launch
    // still runs or the session is ending. The teardown cancels it, and
    // `drain()` waits for it. Once `work` gives its answer the launch no
    // longer waits, so another may start; then `answer` sends that answer,
    // unless the session is ending.
    func startLaunch(
        _ work: @escaping @Sendable () async -> Message?,
        answer: @escaping @Sendable (Message) async -> Void
    ) -> LaunchStart {
        guard teardown == nil else {
            return .ending
        }

        guard launch == nil else {
            return .busy
        }

        // The task begins on this actor, so it can't clear `launch` before
        // this sets it. The slot is freed before the answer goes out: the
        // CLI may send its next launch as soon as it has the answer.
        launch = start { [self] in
            let reply = await work()
            let goesOn = await launchEnded()
            guard goesOn, let reply else {
                return
            }

            await answer(reply)
        }
        return .started
    }

    // Takes the share if it matches; the caller must stop it.
    func take(_ match: ShareMatch) -> ActiveShare? {
        guard let share, Self.matches(share, match) else {
            return nil
        }

        self.share = nil
        return share
    }

    // The share, now shown in `pane`, if it is window `windowID`'s.
    func resize(_ windowID: UInt32, to pane: PixelSize) -> ActiveShare? {
        guard share?.windowID == windowID else {
            return nil
        }

        share?.pane = pane
        return share
    }

    // The share of window `windowID`; nil when that window isn't shared
    // now.
    func share(of windowID: UInt32) -> ActiveShare? {
        guard let share, share.windowID == windowID else {
            return nil
        }

        return share
    }

    // The pane share `shareID` is shown in; nil once it has stopped.
    func pane(of shareID: UInt64) -> PixelSize? {
        guard let share, share.id == shareID else {
            return nil
        }

        return share.pane
    }

    // Ends the session for `end` unless it is already ending: stops the
    // share, logs the end and closes the connection. Every caller returns
    // once that is done, and only the first one's `end` is logged.
    func finish(_ end: SessionEnd) async {
        let teardown = teardown ?? startTeardown(end)
        await teardown.value
    }

    // Returns once every share and launch task has returned. Call after
    // `finish(_:)`, so no task starts meanwhile.
    func drain() async {
        for worker in workers.values {
            await worker.value
        }
    }

    // Starts `work` as a session task, held until it returns.
    private func start(_ work: @escaping @Sendable () async -> Void) -> Task<Void, Never> {
        lastWorkerKey += 1
        let key = lastWorkerKey
        let task = Task {
            await work()
            self.forget(key)
        }
        workers[key] = task
        return task
    }

    private func forget(_ key: Int) {
        workers[key] = nil
    }

    // Frees the launch slot; false once the session is ending, when the
    // connection is closing and a launch answers nothing.
    private func launchEnded() -> Bool {
        launch = nil
        return teardown == nil
    }

    private func startTeardown(_ end: SessionEnd) -> Task<Void, Never> {
        let stopping = share
        share = nil
        // A launch waiting for a window stops waiting and answers nothing.
        launch?.cancel()
        let task = Task { [connection, registry, log] in
            await stopping?.stop(registry: registry, log: log)
            log.record(.ended(end))
            await connection.close()
        }
        teardown = task
        return task
    }

    private static func matches(_ share: ActiveShare, _ match: ShareMatch) -> Bool {
        switch match {
        case .any:
            true
        case .share(let id):
            share.id == id
        case .window(let windowID):
            share.windowID == windowID
        }
    }
}
