import SashwireCore
import Synchronization

/// Wakes a `CaptureTracker` before its next poll is due, as when the pane
/// it captures into was resized, or a button was pressed or released. One
/// task waits at a time.
public final class TrackerWakeup: Sendable {
    private struct State {
        // A signal no wait has taken yet.
        var pending = false

        // A press's signal the tracker hasn't taken yet.
        var pressed = false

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

    /// Wakes the tracker as `signal()` does, for a button press or release
    /// just posted: it then reads a few times shortly after, rather than
    /// at once (`CaptureTracker.followUps`), as the app acts on the event
    /// a few milliseconds after it is posted.
    func signalPress() {
        state.withLock { $0.pressed = true }
        signal()
    }

    /// Wakes the tracker for `event`, just posted: a button's press or
    /// release with `signalPress()`, as a menu opens on a press and a
    /// panel or sheet opens or closes on a release; a key's up with
    /// `signal()`, as a key (⌘O, Esc, Return) acts on its down, so the
    /// change is made by its up. Anything else wakes it not.
    func posted(_ event: InputEvent) {
        if case .mouse(let mouse) = event, mouse.action == .down || event.isRelease {
            signalPress()
        } else if event.isRelease {
            signal()
        }
    }

    /// Whether `signalPress()` was called since the last time this was
    /// asked.
    func takePress() -> Bool {
        state.withLock { state in
            defer { state.pressed = false }
            return state.pressed
        }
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
