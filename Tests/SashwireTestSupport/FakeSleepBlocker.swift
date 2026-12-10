import SashwireAppCore
import Synchronization

/// A `DisplaySleepBlocking` that records each call in order, and refuses
/// as many blocks as a test asks, as macOS refusing the assertion would.
/// Nothing reaches macOS.
public final class FakeSleepBlocker: DisplaySleepBlocking {
    /// A call made to the blocker.
    public enum Call: Equatable, Sendable {
        /// `block()`, granted or refused.
        case block

        /// `unblock()`.
        case unblock
    }

    // The calls so far, and how many more blocks are refused.
    private struct State {
        var calls: [Call] = []
        var refusals: Int
    }

    private let state: Mutex<State>

    /// A blocker that refuses its first `refusals` blocks, then grants
    /// every one.
    public init(refusing refusals: Int = 0) {
        state = Mutex(State(refusals: refusals))
    }

    /// Every call so far, in order, refused blocks included.
    public var calls: [Call] {
        state.withLock { $0.calls }
    }

    /// Records the call. False while refusals remain, using one up.
    public func block() -> Bool {
        state.withLock { state in
            state.calls.append(.block)
            guard state.refusals > 0 else {
                return true
            }

            state.refusals -= 1
            return false
        }
    }

    /// Records the call.
    public func unblock() {
        state.withLock { $0.calls.append(.unblock) }
    }
}
