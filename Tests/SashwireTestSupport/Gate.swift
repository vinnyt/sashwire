import Synchronization

/// Holds the tasks that reach it until it is released, so a test can act
/// while they wait. It records each arrival, and each waiting task that is
/// cancelled.
public final class Gate: Sendable {
    /// Whether tasks wait.
    public enum Mode: Sendable {
        /// Tasks pass at once.
        case open

        /// Tasks wait until `release()`.
        case held
    }

    /// What cancelling a waiting task does.
    public enum OnCancel: Sendable {
        /// It passes the gate.
        case passes

        /// It keeps waiting, like a system call that doesn't watch for
        /// cancellation: only `release()` lets it pass.
        case keepsWaiting
    }

    private struct State {
        var mode: Mode
        var waiting: [AsyncStream<Void>.Continuation] = []

        // Tasks `releaseOne()` let through before they arrived.
        var passes = 0
    }

    private let state: Mutex<State>
    private let onCancel: OnCancel
    private let arrivals = WaitableList<Void>()
    private let cancellations = WaitableList<Void>()

    /// A gate in `mode` whose waiting tasks, when cancelled, do as
    /// `onCancel` says.
    public init(_ mode: Mode, onCancel: OnCancel = .passes) {
        state = Mutex(State(mode: mode))
        self.onCancel = onCancel
    }

    /// Returns at once while the gate is open. While it is held, returns
    /// on `release()`, or when the task is cancelled if `onCancel` is
    /// `.passes`.
    public func pass() async {
        let (wake, continuation) = AsyncStream<Void>.makeStream()
        let held = state.withLock { state in
            guard state.mode == .held else {
                return false
            }
            guard state.passes == 0 else {
                state.passes -= 1
                return false
            }

            state.waiting.append(continuation)
            return true
        }
        arrivals.append(())
        guard held else {
            return
        }

        await withTaskCancellationHandler {
            switch onCancel {
            case .passes:
                for await _ in wake {}
            case .keepsWaiting:
                // An unstructured task doesn't inherit cancellation.
                await Task { for await _ in wake {} }.value
            }
        } onCancel: {
            cancellations.append(())
        }
    }

    /// Opens the gate for good: waiting tasks and later ones pass.
    public func release() {
        let waiting = state.withLock { state in
            state.mode = .open
            defer { state.waiting = [] }
            return state.waiting
        }
        for wake in waiting {
            wake.finish()
        }
    }

    /// Lets one task through while the gate stays held: the oldest one
    /// waiting, else the next to arrive.
    public func releaseOne() {
        let wake = state.withLock { state -> AsyncStream<Void>.Continuation? in
            guard state.mode == .held else {
                return nil
            }
            guard !state.waiting.isEmpty else {
                state.passes += 1
                return nil
            }

            return state.waiting.removeFirst()
        }
        wake?.finish()
    }

    /// Returns once `count` tasks have reached the gate, or the task is
    /// cancelled.
    public func waitForArrivals(_ count: Int) async {
        await arrivals.wait(forCount: count)
    }

    /// Returns once `count` tasks were cancelled while waiting at the
    /// gate, or the task is cancelled.
    public func waitForCancellations(_ count: Int) async {
        await cancellations.wait(forCount: count)
    }
}
