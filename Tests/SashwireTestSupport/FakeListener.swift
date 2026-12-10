import SashwireAppCore
import Synchronization

/// A `Listener` whose clients follow a script. It records every close and
/// lets a test stop it as the system would.
public final class FakeListener: Listener {
    /// One thing `next()` gives.
    public enum Accept: Sendable {
        /// A client connects.
        case peer(IncomingPeer)

        /// Accepting fails with this error.
        case failure(ListenerError)
    }

    /// What `next()` does once the script is used up.
    public enum Ending: Sendable {
        /// Throws `.closed`: the listener is done.
        case closes

        /// Waits, like a blocking accept that ignores cancellation, until
        /// `stopAccepting()` or `close()`; then throws `.closed`.
        case waits

        /// Throws `.transient` every time, like a listener out of
        /// descriptors.
        case failsTransiently
    }

    // What a `next()` does now.
    private enum Step {
        case give(Accept)
        case wait(AsyncStream<Void>)
    }

    private struct State {
        var script: [Accept]
        var ending: Ending

        // Wakes the waiting `next()`.
        var acceptor: AsyncStream<Void>.Continuation?
    }

    private let state: Mutex<State>
    private let closes = WaitableList<Void>()

    /// A listener whose clients do `script`, then `ending`.
    public init(_ script: [Accept] = [], then ending: Ending = .closes) {
        state = Mutex(State(script: script, ending: ending))
    }

    /// How many times `close()` was called.
    public var closeCount: Int {
        closes.elements.count
    }

    /// Returns once `close()` was called, or the task is cancelled.
    public func waitForClose() async {
        await closes.wait(forCount: 1)
    }

    /// From now on `next()` throws `.closed`, as when something else closes
    /// the socket. It isn't a call to `close()`.
    public func stopAccepting() {
        end()
    }

    /// The next scripted client or error, or what `ending` says once the
    /// script is used up.
    public func next() async throws(ListenerError) -> IncomingPeer {
        while true {
            switch nextStep() {
            case .give(.peer(let peer)):
                return peer
            case .give(.failure(let error)):
                throw error
            case .wait(let wake):
                // An unstructured task doesn't inherit cancellation, so only
                // `stopAccepting()` or `close()` ends this wait.
                await Task { for await _ in wake {} }.value
            }
        }
    }

    /// Records the close; `next()` throws `.closed` from now on, and a
    /// waiting one wakes to throw it.
    public func close() async {
        end()
        closes.append(())
    }

    // Drops the rest of the script and wakes a waiting `next()` to throw
    // `.closed`.
    private func end() {
        let acceptor = state.withLock { state in
            state.script = []
            state.ending = .closes
            defer { state.acceptor = nil }
            return state.acceptor
        }
        acceptor?.finish()
    }

    private func nextStep() -> Step {
        state.withLock { state in
            guard state.script.isEmpty else {
                return .give(state.script.removeFirst())
            }

            switch state.ending {
            case .closes:
                return .give(.failure(.closed))
            case .failsTransiently:
                return .give(.failure(.transient))
            case .waits:
                let (wake, continuation) = AsyncStream<Void>.makeStream()
                state.acceptor = continuation
                return .wait(wake)
            }
        }
    }
}
