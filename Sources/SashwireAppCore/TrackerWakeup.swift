import Synchronization

/// Wakes a `CaptureTracker` before its next poll is due, as when the pane
/// it captures into was resized. One task waits at a time.
public final class TrackerWakeup: Sendable {
    private struct State {
        // A signal no wait has taken yet.
        var pending = false
        var waiter: CheckedContinuation<Void, Never>?
    }

    private let state = Mutex(State())

    /// A wakeup with no signal pending.
    public init() {}

    /// Wakes the waiting `wait()`, or keeps the signal for the next one.
    public func signal() {
        let waiter = state.withLock { state in
            guard let waiter = state.waiter else {
                state.pending = true
                return nil as CheckedContinuation<Void, Never>?
            }

            state.waiter = nil
            return waiter
        }
        waiter?.resume()
    }

    /// Returns once signalled, taking the signal (one sent while no one
    /// waited counts), or once the task is cancelled. A cancelled wait
    /// still takes a signal already pending; otherwise it takes none, and
    /// the next signal is kept for a later wait.
    public func wait() async {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let resumeNow = state.withLock { state in
                    if state.pending {
                        state.pending = false
                        return true
                    }

                    guard !Task.isCancelled else {
                        return true
                    }

                    state.waiter = continuation
                    return false
                }
                if resumeNow {
                    continuation.resume()
                }
            }
        } onCancel: {
            let waiter = state.withLock { state in
                defer { state.waiter = nil }
                return state.waiter
            }
            waiter?.resume()
        }
    }
}
