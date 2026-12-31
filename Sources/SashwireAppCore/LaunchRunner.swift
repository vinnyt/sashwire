import SashwireCore

// Starts the app one `launch` names, waits for its first window that can
// be shown, and gives the launch's answer: that app's entry in the window
// list, or why not. It runs as a session task, so the session goes on
// reading requests meanwhile; the session sends the answer.
//
// Only a bundle in a scan made for this launch is opened, by its scanned
// URL, and only when its folder, file name and identifier are the ones
// the launch names: the wire checks no more than their lengths.
//
// Every wait has a limit, timed by the session's sleeper. The open may
// take `openLimit`, since a first launch can stop at a prompt on the Mac
// (Gatekeeper, Rosetta) until someone answers it; the window wait after it
// takes up to `checkLimit` waits of `checkInterval`. So a launch waits 20 s
// at most (10 s + 10 s), besides the scan and the catalog reads.
struct LaunchRunner: Sendable {
    // How an open ended.
    private enum Opening: Sendable {
        case started(pid: Int32)

        // It failed, gave a process ID that names no process, took longer
        // than `openLimit`, or the launch was cancelled meanwhile.
        case notStarted
    }

    // How long it waits between checks for the app's window.
    static let checkInterval: Duration = .milliseconds(250)

    // How many waits it makes before giving up: 40 of 250 ms, 10 s. The
    // first check comes at once, and one follows each wait.
    static let checkLimit = 40

    // How long the open may take before the app counts as not started.
    static let openLimit: Duration = .seconds(10)

    private let dependencies: SessionDependencies

    init(dependencies: SessionDependencies) {
        self.dependencies = dependencies
    }

    // Launches `target`; the answer to request `id`, whose errors name
    // `id`, or nil once the launch is cancelled (the session is ending).
    // Cancellation is checked after the scan, after the open and at each
    // wait for a window. A cancellation that lands just after a check can
    // still start the open or the first catalog read, but nothing after
    // it; the session, ending, sends no answer then.
    func run(_ target: LaunchTarget, answering id: RequestID) async -> Message? {
        let scan = await dependencies.launching.scanner.bundles()
        guard !Task.isCancelled else {
            return nil
        }

        guard
            let bundle = InstalledAppList.bundle(
                for: target, in: scan, excludingBundleID: dependencies.ownBundleID)
        else {
            return .error(SessionReplies.noSuchApp.keyed(.request(id)))
        }

        let name = InstalledAppList.name(of: bundle)
        let opening = await open(bundle)
        guard !Task.isCancelled else {
            return nil
        }

        guard case .started(let pid) = opening else {
            return .error(SessionReplies.couldNotStart(name).keyed(.request(id)))
        }

        return await waitForWindow(of: pid, named: name, answering: id)
    }

    // Opens `bundle`, giving up after `openLimit`.
    //
    // `AppLaunching.open` may never return and may ignore cancellation, as
    // `NSWorkspace` does while a prompt waits, so it is never awaited. It
    // runs in a task of its own and yields its answer to a stream; awaiting
    // the stream, unlike the task, ends when the launch is cancelled. That
    // answer and the limit's sleep race in a task group: the first wins and
    // the other is cancelled. An open that never returns is left to the
    // system, and its late answer goes nowhere.
    private func open(_ bundle: ScannedBundle) async -> Opening {
        let (answers, answer) = AsyncStream.makeStream(of: Opening.self)
        let launcher = dependencies.launching.launcher
        let opener = Task {
            answer.yield(await Self.opening(bundle, with: launcher))
            answer.finish()
        }
        // An open that watches for cancellation can stop once it has lost.
        defer { opener.cancel() }

        return await withTaskGroup(of: Opening.self) { group in
            group.addTask { await answers.first { _ in true } ?? .notStarted }
            group.addTask { await openTimeout() }
            let first = await group.next() ?? .notStarted
            group.cancelAll()
            return first
        }
    }

    // `.notStarted` once `openLimit` has passed. A sleeper that fails
    // can't time the open, so its time is up then too. A cancelled sleep
    // means the open won, or the launch was cancelled, which `run` checks.
    private func openTimeout() async -> Opening {
        try? await dependencies.sleeper.sleep(for: Self.openLimit)
        return .notStarted
    }

    // What `launcher` gives opening `bundle`. A process ID ≤ 0 names no
    // process (`NSWorkspace` gives -1 for one it can't name), so the app
    // counts as not started.
    private static func opening(
        _ bundle: ScannedBundle, with launcher: any AppLaunching
    ) async -> Opening {
        do throws(LaunchFailure) {
            let pid = try await launcher.open(bundle.url)
            return pid > 0 ? .started(pid: pid) : .notStarted
        } catch {
            return .notStarted
        }
    }

    // `.launchReply` to request `id` once process `pid` has a window in
    // the list, checked at once and after each of up to `checkLimit`
    // waits; after the last check, `noWindowYet`. Nil when a wait is
    // cancelled. A sleeper that fails otherwise can't time the wait, which
    // ends then as if used up.
    private func waitForWindow(
        of pid: Int32, named name: String, answering id: RequestID
    ) async -> Message? {
        for check in 0...Self.checkLimit {
            if check > 0 {
                do {
                    try await dependencies.sleeper.sleep(for: Self.checkInterval)
                } catch is CancellationError {
                    return nil
                } catch {
                    return Task.isCancelled ? nil : Self.noWindowYet(name, answering: id)
                }
            }

            if let entry = await listedEntry(of: pid) {
                return .launchReply(id, entry)
            }
        }

        return Self.noWindowYet(name, answering: id)
    }

    // `noWindowYet` for app `name`, refusing request `id`.
    private static func noWindowYet(_ name: String, answering id: RequestID) -> Message {
        .error(SessionReplies.noWindowYet(name).keyed(.request(id)))
    }

    // Process `pid`'s entry as the window list gives it, if it has a
    // window there. A catalog that fails counts as no window yet.
    private func listedEntry(of pid: Int32) async -> AppEntry? {
        guard let windows = try? await dependencies.catalog.windows() else {
            return nil
        }

        let apps = CatalogFilter.apps(
            from: windows, excludingBundleID: dependencies.ownBundleID,
            control: dependencies.permissions.control)
        return apps.first { $0.pid == pid && !$0.windows.isEmpty }
    }
}
