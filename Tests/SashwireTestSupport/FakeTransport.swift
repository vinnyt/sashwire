import SashwireCLI
import Synchronization

/// A `Transport` whose connection attempts follow a script. It counts the
/// attempts.
///
/// After `limit` attempts every later one fails with `.failed`, which a
/// connector doesn't retry, so a retry loop that never ends stops rather
/// than spinning a CPU until the test's time limit.
public final class FakeTransport: Transport {
    /// What one connection attempt does.
    public enum Attempt: Sendable {
        /// Connects to this server.
        case connects(ConnectedServer)

        /// Fails with this.
        case fails(ConnectFailure)
    }

    /// Attempts allowed by default: far more than any test's script.
    public static let defaultLimit = 100

    private struct State {
        var script: [Attempt]
        var attempts = 0
    }

    private let ending: ConnectFailure
    private let limit: Int
    private let state: Mutex<State>

    /// A transport whose attempts do `script`, then fail with `ending`,
    /// until `limit` of them.
    public init(
        _ script: [Attempt],
        then ending: ConnectFailure = .notRunning,
        limit: Int = defaultLimit
    ) {
        self.ending = ending
        self.limit = limit
        state = Mutex(State(script: script))
    }

    /// How many times `connect()` was called, including attempts refused
    /// for being over the limit.
    public var attempts: Int {
        state.withLock { $0.attempts }
    }

    /// The next scripted attempt's server, or its failure; `.failed` once
    /// the limit is used up.
    public func connect() async throws(ConnectFailure) -> ConnectedServer {
        let attempt = state.withLock { state in
            state.attempts += 1
            guard state.attempts <= limit else {
                return Attempt.fails(.failed)
            }

            return state.script.isEmpty ? Attempt.fails(ending) : state.script.removeFirst()
        }

        switch attempt {
        case .connects(let server):
            return server
        case .fails(let failure):
            throw failure
        }
    }
}
