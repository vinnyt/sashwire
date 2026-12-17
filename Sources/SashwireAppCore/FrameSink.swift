import SashwireCore
import Synchronization

/// Why a capture ended on its own.
public enum CaptureEnd: Equatable, Sendable {
    /// The shared window was closed.
    case windowClosed

    /// The shared window can't be captured on its display any more: it
    /// moved to another display or off every display, or no output size
    /// fits the pane.
    case leftDisplay

    /// The shared window went to the Dock, its app was hidden, or it went
    /// to another Space.
    case leftScreen

    /// Capture stopped for another reason.
    case failed
}

/// What capture sends a session.
public enum CaptureEvent: Equatable, Sendable {
    /// A new frame of the shared window.
    case frame(Frame)

    /// Capture ended; no event follows.
    case ended(CaptureEnd)
}

/// Where capture sends frames, and how it says capture ended.
///
/// The session reads the events from the stream `make()` returns. Only
/// the newest event waits there, so a session that falls behind skips to
/// the latest frame rather than queueing old ones.
public struct FrameSink: Sendable {
    // Events that wait for the session: only the newest.
    private static let waitingEvents = 1

    private let channel: Channel

    /// A sink and the stream its events arrive on.
    public static func make() -> (FrameSink, AsyncStream<CaptureEvent>) {
        let (events, continuation) = AsyncStream.makeStream(
            of: CaptureEvent.self, bufferingPolicy: .bufferingNewest(waitingEvents))
        return (FrameSink(channel: Channel(continuation)), events)
    }

    /// Sends `frame`, replacing a frame the session hasn't read yet.
    /// Dropped once capture has ended.
    public func deliver(_ frame: Frame) {
        channel.send(.frame(frame))
    }

    /// Sends `.ended(reason)`, replacing a frame the session hasn't read
    /// yet, then finishes the stream. Only the first call has an effect.
    public func end(_ reason: CaptureEnd) {
        channel.finish(with: .ended(reason))
    }
}

// The stream's continuation until capture ends. Sending and finishing
// take one lock, so a frame delivered while capture ends can't take the
// end event's place in the one-event buffer.
private final class Channel: Sendable {
    private let continuation: Mutex<AsyncStream<CaptureEvent>.Continuation?>

    init(_ continuation: AsyncStream<CaptureEvent>.Continuation) {
        self.continuation = Mutex(continuation)
    }

    func send(_ event: CaptureEvent) {
        continuation.withLock { open in
            // After the session stops reading, the event is dropped.
            _ = open?.yield(event)
        }
    }

    func finish(with event: CaptureEvent) {
        continuation.withLock { open in
            guard let current = open else {
                return
            }

            current.yield(event)
            current.finish()
            open = nil
        }
    }
}
