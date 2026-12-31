import SashwireCore

// What an `AppSession` changes while it runs. The session's tasks (the
// request loop, each share's frame and tracking tasks, a launch, a list
// read, and cancellation) race to stop shares and to end the session, so
// every change here is atomic: whoever takes a share from `SessionState`
// stops it, and no one else; the first `finish(_:)` tears the session
// down and every other waits for it.

// A window being shared, and the tasks that serve it.
struct ActiveShare: Sendable {
    // The share's ID in the registry, which also names it in the session.
    let id: UInt64

    let windowID: UInt32

    // The process ID of the window's app.
    let appPID: Int32

    // The window's app, which macOS may not let Sashwire control.
    let bundleID: String
    let appName: String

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

    // Sends the window back where the show brought it from (`WindowBringer`).
    let bringer: WindowBringer

    // The pane the CLI shows the window in.
    var pane: PixelSize

    // Send the frames and follow the window; set when installed.
    var workers: [Task<Void, Never>] = []

    // Ends fitting the window to the pane first, so nothing fits it while
    // the share stops. Then releases every key and button the share's
    // input holds, stops the tasks and the capture, puts the window back
    // as it was before it was fitted, then where the show brought it from,
    // as the share leaves `BroughtWindows`: to the Dock, or its app
    // hidden, once no other share needs it here. Last it removes the
    // registry entry and logs it. Only whoever took the share from
    // `SessionState` calls this.
    func stop(registry: ShareRegistry, log: any SessionLog) async {
        await fitter.end()
        await input.stop()
        for worker in workers {
            worker.cancel()
        }
        await stream.stop()
        await fitter.restore()
        await bringer.leave(FocusTarget(pid: appPID, windowID: windowID))
        await registry.remove(id)
        log.record(.stoppedSharing(windowID: windowID))
    }
}

// Which share `SessionState.take(_:)` takes.
enum ShareMatch: Sendable {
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

// The client label, the shares, the run of refusals and how the session
// ends.
actor SessionState {
    private let connection: any Connection
    private let registry: ShareRegistry
    private let log: any SessionLog

    // The session's shares, by window ID: one share per window.
    private var shares: [UInt32: ActiveShare] = [:]

    // Every share, launch and list task still running, by key, so the
    // session can wait for them. Each lets go of itself as it returns, so
    // shares, launches and lists that come and go leave none behind.
    private var workers: [Int: Task<Void, Never>] = [:]
    private var lastWorkerKey = 0

    // The launch running now, if any; also among `workers`.
    private var launch: Task<Void, Never>?

    // The list requests waiting for the next read, oldest first, and the
    // task reading for them, if any; also among `workers`.
    private var lists: [RequestID] = []
    private var lister: Task<Void, Never>?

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

    // How many share, launch and list tasks are still running.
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

    // Makes `share` its window's share and starts, as its tasks, the work
    // `startWorkers` gives. Once the session is ending, or while it shares
    // that window already, nothing starts: `share` comes back for the
    // caller to stop.
    func install(
        _ share: ActiveShare,
        startWorkers: @Sendable (ActiveShare) -> [@Sendable () async -> Void]
    ) -> ActiveShare? {
        guard teardown == nil, shares[share.windowID] == nil else {
            return share
        }

        var installed = share
        installed.workers = startWorkers(share).map(start)
        shares[share.windowID] = installed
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

    // Queues list request `id`. One read runs at a time, as a session
    // task: the requests that come while it runs wait, and once it has
    // answered, one more read answers them all, each by its id, oldest
    // first, through `answer`. So a burst costs the read running and one
    // more, each request is answered once, from a read that started after
    // it came. `read` and `answer` are the same for every request of a
    // session; the call that starts the task gives the ones it uses. The
    // teardown cancels the read running, which answers nothing, and drops
    // the requests waiting; once the session is ending, nothing is queued.
    func queueList(
        _ id: RequestID,
        read: @escaping @Sendable () async -> WindowList,
        answer: @escaping @Sendable (Message) async -> Void
    ) {
        guard teardown == nil else {
            return
        }

        lists.append(id)
        guard lister == nil else {
            return
        }

        // The task begins on this actor, so it can't take the requests, or
        // clear `lister`, before this sets it.
        lister = start { [self] in
            while let ids = await nextLists() {
                let list = await read()
                for id in ids {
                    guard await !isEnding else {
                        break
                    }

                    await answer(list.answer(id))
                }
            }
        }
    }

    // Takes the share `match` names, if there is one; the caller must stop
    // it.
    func take(_ match: ShareMatch) -> ActiveShare? {
        switch match {
        case .share(let id):
            guard let windowID = share(withID: id)?.windowID else {
                return nil
            }

            return shares.removeValue(forKey: windowID)
        case .window(let windowID):
            return shares.removeValue(forKey: windowID)
        }
    }

    // Window `windowID`'s share, now shown in `pane`; nil when that window
    // isn't shared now.
    func resize(_ windowID: UInt32, to pane: PixelSize) -> ActiveShare? {
        shares[windowID]?.pane = pane
        return shares[windowID]
    }

    // The share of window `windowID`; nil when that window isn't shared
    // now.
    func share(of windowID: UInt32) -> ActiveShare? {
        shares[windowID]
    }

    // The pane share `shareID` is shown in; nil once it has stopped. A
    // later share of the same window has another ID, so a stopped share's
    // tracker never reads the later one's pane.
    func pane(of shareID: UInt64) -> PixelSize? {
        share(withID: shareID)?.pane
    }

    // Ends the session for `end` unless it is already ending: stops every
    // share, logs the end and closes the connection. Every caller returns
    // once that is done, and only the first one's `end` is logged.
    func finish(_ end: SessionEnd) async {
        let teardown = teardown ?? startTeardown(end)
        await teardown.value
    }

    // Returns once every share, launch and list task has returned. Call
    // after `finish(_:)`, so no task starts meanwhile.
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

    // Share `id`, if it still runs.
    private func share(withID id: UInt64) -> ActiveShare? {
        shares.values.first { $0.id == id }
    }

    // Frees the launch slot; false once the session is ending, when the
    // connection is closing and a launch answers nothing.
    private func launchEnded() -> Bool {
        launch = nil
        return teardown == nil
    }

    // Every list request waiting, oldest first, taken off the queue for
    // the next read; nil, freeing the list task's slot, when none waits,
    // as once the teardown has dropped them.
    private func nextLists() -> [RequestID]? {
        guard !lists.isEmpty else {
            lister = nil
            return nil
        }

        defer { lists = [] }
        return lists
    }

    // Takes every share, so no one else stops them, and stops them side by
    // side: their captures stop, and their put-backs wait between tries,
    // at the same time. Their Accessibility reads and writes still go one
    // at a time, on one app-wide queue (`AXWindowResizer`), so slow apps'
    // put-backs add up against the app's 2 s stop limit at quit
    // (`AppServer.stopLimit`). A share whose capture is still starting
    // isn't among them: once its start returns, its show finds the session
    // ending, or `install(_:startWorkers:)` refuses it, and the show stops
    // it.
    private func startTeardown(_ end: SessionEnd) -> Task<Void, Never> {
        let stopping = Array(shares.values)
        shares = [:]
        // A launch waiting for a window stops waiting, and a list read
        // stops placing windows; neither answers, and no list request
        // waiting is read.
        launch?.cancel()
        lister?.cancel()
        lists = []
        let task = Task { [connection, registry, log] in
            await withDiscardingTaskGroup { group in
                for share in stopping {
                    group.addTask {
                        await share.stop(registry: registry, log: log)
                    }
                }
            }
            log.record(.ended(end))
            await connection.close()
        }
        teardown = task
        return task
    }
}
