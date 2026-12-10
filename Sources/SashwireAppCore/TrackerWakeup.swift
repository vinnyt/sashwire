import SashwireCore
import Synchronization

/// The reads a posted event asks of a share's tracker
/// (`TrackerWakeup.ask(_:)`).
enum ReadRequest: Equatable, Sendable {
    /// After a button's press, which may open a menu: reads
    /// `CaptureTracker.followUps` later, which don't ask the app for its
    /// panel or sheet.
    case press

    /// After a button's release, which may open or close a panel or
    /// sheet: reads `CaptureTracker.followUps` later.
    case release

    /// After a key's up, or a key typed as text (no key code), down and
    /// up at once: a read at once, as a key (⌘O, Esc, Return) acts on its
    /// down, and one `CaptureTracker.keyFollowUp` later, for a menu or
    /// completion list that comes late.
    case keyUp

    /// What `event`, just posted, asks for; nil for anything else.
    init?(posted event: InputEvent) {
        switch event {
        case .mouse(let mouse) where mouse.action == .down:
            self = .press
        case .mouse(let mouse) where mouse.action == .up:
            self = .release
        case .key(let key) where key.phase == .up || key.keyCode == nil:
            self = .keyUp
        default:
            return nil
        }
    }
}

/// Wakes a `CaptureTracker` before its next poll is due, as when the pane
/// it captures into was resized, or a button was pressed or released. One
/// task waits at a time.
public final class TrackerWakeup: Sendable {
    private struct State {
        // A signal no wait has taken yet.
        var pending = false

        // The last request the tracker hasn't taken yet.
        var request: ReadRequest?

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

    /// Wakes the tracker as `signal()` does, asking for `request`'s
    /// reads; it replaces a request not taken yet.
    func ask(_ request: ReadRequest) {
        state.withLock { $0.request = request }
        signal()
    }

    /// Asks for the reads `event`, just posted, asks for, if any
    /// (`ReadRequest(posted:)`).
    func posted(_ event: InputEvent) {
        if let request = ReadRequest(posted: event) {
            ask(request)
        }
    }

    /// The request asked since the last time this was asked, if any.
    func takeRequest() -> ReadRequest? {
        state.withLock { state in
            defer { state.request = nil }
            return state.request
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
