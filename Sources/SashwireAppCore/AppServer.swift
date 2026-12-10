import SashwireCore
import Synchronization

/// What claiming Sashwire's socket found.
public enum SocketClaim: Sendable {
    /// The socket is Sashwire.app's: serve on this listener.
    case claimed(any Listener)

    /// Sashwire.app, running as this user, already serves on the socket.
    case anotherSashwireRunning

    /// Another program holds the socket: it isn't this user's, isn't
    /// signed as Sashwire.app, or couldn't be checked. Sashwire.app
    /// doesn't serve.
    case heldByOtherProgram

    /// The socket couldn't be set up.
    case setupFailed
}

/// Claims Sashwire's socket and serves the CLIs that connect to it.
///
/// `claim(using:)` binds the socket. When a program already listens on it,
/// that program is another Sashwire.app only if its facts satisfy the
/// `ServerPolicy` the CLI applies; anything else holding the socket is
/// logged, and nothing is served or removed. A bind that lost the path to
/// a program binding it at the same moment is tried once more, which
/// finds that program listening: of two copies started together, the
/// loser sees the winner.
///
/// `start(using:report:)` claims and then serves in the background, and
/// `stop(within:)` ends that, waiting a bounded time, as the app quits.
///
/// `serve(_:)` runs one `AppSession` per CLI that connects, all at once.
/// A CLI whose credentials couldn't be read is refused as `.unverifiable`.
/// A failed accept is logged, and the next waits `acceptBackoff`, so a
/// listener that keeps failing can't spin a CPU.
public final class AppServer: Sendable {
    /// How long the server waits after a failed accept before the next.
    public static let acceptBackoff: Duration = .milliseconds(100)

    /// How long `stop(within:)` waits, by default, for the claim and the
    /// sessions to end before it returns anyway.
    public static let stopLimit: Duration = .seconds(2)

    // What `start(using:report:)` began.
    private enum Lifecycle {
        case idle
        case running(Task<Void, Never>)
        case stopped
    }

    // Whether the accept loop goes on.
    private enum Next {
        case accept
        case stop
    }

    private let dependencies: SessionDependencies
    private let serverPolicy: ServerPolicy
    private let activity: SessionActivity
    private let lifecycle = Mutex(Lifecycle.idle)

    /// A server whose sessions use `dependencies`, and that recognises
    /// another Sashwire.app on the socket by `serverPolicy`. `activity`
    /// counts each CLI from its accept until its session ends; by default
    /// the count is reported nowhere.
    public init(
        dependencies: SessionDependencies,
        serverPolicy: ServerPolicy,
        activity: SessionActivity = SessionActivity { _ in }
    ) {
        self.dependencies = dependencies
        self.serverPolicy = serverPolicy
        self.activity = activity
    }

    /// Claims the socket with `binder`. Logs `.socketHeldByOtherProgram`
    /// or `.socketSetupFailed` when the claim yields no listener for those
    /// reasons; finding another Sashwire.app isn't logged.
    public func claim(using binder: any SocketBinder) async -> SocketClaim {
        do throws(SocketBindError) {
            return .claimed(try await bind(with: binder))
        } catch {
            return refusal(error)
        }
    }

    /// Claims the socket with `binder` in the background, gives `report`
    /// what the claim found, then serves a claimed socket until
    /// `stop(within:)`. Once a stop has begun nothing is reported, and a
    /// socket the claim still finds is closed at once. Starting twice, or
    /// after a stop, does nothing.
    public func start(
        using binder: any SocketBinder,
        report: @escaping @Sendable (SocketClaim) async -> Void
    ) {
        lifecycle.withLock { lifecycle in
            guard case .idle = lifecycle else {
                return
            }

            lifecycle = .running(Task { await claimAndServe(binder, report: report) })
        }
    }

    /// Stops what `start(using:report:)` began and waits until it has
    /// ended, or `limit` has passed (timed with the dependencies'
    /// sleeper), whichever is first. A claim still running is waited for,
    /// and the socket it claims closed; serving ends as when `serve(_:)`
    /// is cancelled, closing the listener once and stopping every session.
    /// Returns at once if nothing was started; no start follows.
    public func stop(within limit: Duration = stopLimit) async {
        let running = lifecycle.withLock { lifecycle in
            defer { lifecycle = .stopped }
            guard case .running(let task) = lifecycle else {
                return nil as Task<Void, Never>?
            }

            return task
        }
        guard let running else {
            return
        }

        running.cancel()
        await waitAtMost(limit, for: running)
    }

    /// Serves `listener` until it reports `.closed`, the server can't wait
    /// out a failed accept, or the task is cancelled (which closes the
    /// listener, ending a waiting `next()`). Then closes the listener,
    /// cancels every running session and returns once they have all
    /// ended. Calls the listener's `close()` exactly once.
    public func serve(_ listener: any Listener) async {
        let closer = ListenerCloser(listener)
        await withTaskCancellationHandler {
            await withDiscardingTaskGroup { group in
                await accept(from: listener, into: &group)
                await closer.close()
                group.cancelAll()
            }
        } onCancel: {
            // A waiting `next()` doesn't watch for cancellation; closing
            // the listener ends it.
            closer.start()
        }
    }

    // MARK: - Claiming

    // `binder`'s listener, binding once more if the first bind lost the
    // path to another program binding it at the same moment.
    private func bind(with binder: any SocketBinder) async throws(SocketBindError)
        -> any Listener
    {
        do throws(SocketBindError) {
            return try await binder.bind()
        } catch {
            guard error == .pathTaken else {
                throw error
            }

            return try await binder.bind()
        }
    }

    // What a failed bind means. Only a listener `serverPolicy` trusts is
    // another Sashwire.app; the log never holds the holder's facts. A path
    // taken again on the second try is held by a program that isn't
    // listening as Sashwire.app does.
    private func refusal(_ error: SocketBindError) -> SocketClaim {
        switch error {
        case .liveListener(let facts) where serverPolicy.evaluate(facts) == .trusted:
            return .anotherSashwireRunning
        case .liveListener, .pathTaken:
            dependencies.log.record(.socketHeldByOtherProgram)
            return .heldByOtherProgram
        case .setupFailed:
            dependencies.log.record(.socketSetupFailed)
            return .setupFailed
        }
    }

    // MARK: - Starting and stopping

    // Claims, reports the claim unless stopping, and serves a claimed
    // socket. When stopping, `serve` starts cancelled, so it closes the
    // listener at once.
    private func claimAndServe(
        _ binder: any SocketBinder, report: @Sendable (SocketClaim) async -> Void
    ) async {
        let claim = await claim(using: binder)
        if !Task.isCancelled {
            await report(claim)
        }

        guard case .claimed(let listener) = claim else {
            return
        }

        await serve(listener)
    }

    // Returns once `task` has ended or `limit` has passed. Awaiting a
    // task's value ignores cancellation, so a task of its own relays the
    // end, and the wait that loses is cancelled.
    private func waitAtMost(_ limit: Duration, for task: Task<Void, Never>) async {
        let (ended, end) = AsyncStream<Void>.makeStream()
        Task {
            await task.value
            end.finish()
        }
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                for await _ in ended {}
            }
            group.addTask { [sleeper = dependencies.sleeper] in
                try? await sleeper.sleep(for: limit)
            }
            await group.next()
            group.cancelAll()
        }
    }

    // MARK: - Serving

    // Accepts CLIs until the loop stops, starting a session in `group` for
    // each. A CLI counts as connected from its accept until its session's
    // `run()` returns, refused or not; a task added once the group is
    // cancelled still runs, so every count is matched.
    private func accept(from listener: any Listener, into group: inout DiscardingTaskGroup) async {
        var next = Next.accept
        while next == .accept {
            next = await acceptOne(from: listener, into: &group)
        }
    }

    private func acceptOne(
        from listener: any Listener, into group: inout DiscardingTaskGroup
    ) async -> Next {
        do throws(ListenerError) {
            let peer = try await listener.next()
            activity.enter()
            group.addTask {
                await self.session(for: peer).run()
                self.activity.leave()
            }
            return .accept
        } catch {
            switch error {
            case .closed:
                return .stop
            case .transient:
                dependencies.log.record(.acceptFailed)
                return await backOff()
            }
        }
    }

    // Waits `acceptBackoff`. Stops the loop when the wait is cancelled or
    // fails: retrying at once could spin.
    private func backOff() async -> Next {
        do {
            try await dependencies.sleeper.sleep(for: Self.acceptBackoff)
            return .accept
        } catch {
            return .stop
        }
    }

    // The session for `peer`. Without a verifier its facts can't be
    // gathered, so the session refuses it as `.unverifiable`.
    private func session(for peer: IncomingPeer) -> AppSession {
        AppSession(
            connection: peer.connection,
            verifier: peer.verifier ?? UnreadableCredentials(),
            dependencies: dependencies)
    }
}

// Stands in for a peer whose credentials couldn't be read: gathering its
// facts always fails.
private struct UnreadableCredentials: PeerVerifier {
    struct Unreadable: Error {}

    func facts() async throws -> PeerFacts {
        throw Unreadable()
    }
}
