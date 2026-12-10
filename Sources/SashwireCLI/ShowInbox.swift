import Foundation
import SashwireCore

/// A signal that the session has to act on.
public enum TerminalSignal: Equatable, Sendable {
    /// The session should end, for example because the SSH connection hung
    /// up.
    case terminate

    /// The terminal changed size.
    case resize
}

/// Something that happened while the session runs, whose pane shows the
/// picker or a window, for its main loop.
public enum ShowEvent: Equatable, Sendable {
    /// Bytes typed in the terminal.
    case input(Data)

    /// A signal the process received.
    case signal(TerminalSignal)

    /// A new image of the shown window.
    case frame(Frame)

    /// A message from Sashwire.app other than a frame, error replies
    /// among them. `ShowInbox` turns a frame message into `frame(_:)`.
    case server(Message)

    /// Sashwire.app closed the connection.
    case serverClosed

    /// The connection to Sashwire.app failed.
    case linkFailed(CLIFailure)

    /// The terminal's input ended.
    case inputClosed

    /// A deadline passed, such as the Kitty probe's.
    case timeout

    /// The parser's wait for more bytes after the read numbered so ran
    /// out: what waits can be ended. Not an end of the show; one for an
    /// earlier read is ignored.
    case inputIdle(UInt64)

    /// The ticker numbered so says it is time to ask for the list again:
    /// the picker's, a shown window's for its new-window hint, or the
    /// follow's while the session waits for the app's new window. One of
    /// an earlier ticker is ignored.
    case tick(UInt64)
}

/// An event the inbox handed out, and how long it waited there.
public struct TimedEvent: Equatable, Sendable {
    /// The event.
    public let event: ShowEvent

    /// From `post(_:)` to `nextTimed()`; zero for an event handed straight
    /// to a waiting `nextTimed()`.
    public let waited: Duration

    /// `event`, which waited `waited`.
    public init(event: ShowEvent, waited: Duration) {
        self.event = event
        self.waited = waited
    }
}

/// Frames the inbox never handed out, counted since it was made.
public struct InboxCounts: Equatable, Sendable {
    /// Frames replaced by a newer one before `next()` took them. Frames
    /// discarded by `close()` or as another window's aren't counted.
    public var replaced: Int

    /// Frames the app numbered but that never arrived: gaps in the
    /// sequence numbers of the kept frames of one window. A frame of
    /// another window, or one whose number doesn't go up, as a new share's
    /// first frame, starts counting again.
    public var skippedByApp: Int

    /// `replaced` replaced frames and `skippedByApp` skipped by the app.
    public init(replaced: Int, skippedByApp: Int) {
        self.replaced = replaced
        self.skippedByApp = skippedByApp
    }
}

/// The mailbox that the session's tasks post events into and its main
/// loop takes them from. The session runs `sashwire` and `sashwire show`;
/// its pane shows the picker or a window.
///
/// Frames are lossy: a new frame replaces one not yet taken, so a slow
/// terminal only ever has the latest frame waiting. Every other event is
/// kept, in order, and comes out before the waiting frame:
///
///     post: frame 1, frame 2, input "q"  ->  next: input "q", frame 2
///
/// This holds however a frame arrives: `.server(.frame(f))` is posted as
/// `.frame(f)`, so `next()` only ever returns frames as `.frame`.
///
/// Once `showFrames(of:)` names the window shown, frames of any other
/// window, such as the last of a share that was replaced, are dropped as
/// they are posted, so they can't replace one of the shown window's
/// waiting; with no window shown, every frame is. Until the first call,
/// every frame is kept.
///
/// While a frame is being written, `holdFrames()` keeps frames back: other
/// events still come out, and the newest frame waits until
/// `releaseFrames()`, replacing older ones as usual. Holds add up: frames
/// come out once each hold is released.
///
/// Each event is stamped with `Stopwatch.now()` when it is posted, so
/// `nextTimed()` can say how long it waited; `counts` says how many frames
/// were never handed out.
///
/// There is one consumer. A `next()` called while another `next()` waits
/// is a programming error; it returns `nil` at once and leaves the first
/// one waiting. After `close()`, pending events are gone, `post(_:)` does
/// nothing and `next()` returns `nil`. Cancelling a waiting `next()`
/// doesn't end it; `close()` or the next event does.
public actor ShowInbox {
    // Whether the inbox still takes and hands out events.
    private enum State {
        case open
        case closed
    }

    // Which windows' frames the inbox keeps.
    private enum FrameFilter {
        // Every window's: `showFrames(of:)` wasn't called yet.
        case everyWindow

        // Only the window with this id's.
        case window(UInt32)

        // No window's: none is shown.
        case noWindow

        // Whether `frame` is kept.
        func keeps(_ frame: Frame) -> Bool {
            switch self {
            case .everyWindow:
                true
            case .window(let id):
                frame.windowID == id
            case .noWindow:
                false
            }
        }
    }

    // An event and the stopwatch's reading when it was posted.
    private struct Stamped {
        let event: ShowEvent
        let postedAt: Duration
    }

    // A frame and the stopwatch's reading when it was posted.
    private struct StampedFrame {
        let frame: Frame
        let postedAt: Duration
    }

    // The window and sequence number of a kept frame.
    private struct FrameNumber {
        let windowID: UInt32
        let sequence: UInt64
    }

    /// The frames never handed out so far.
    public private(set) var counts = InboxCounts(replaced: 0, skippedByApp: 0)

    // Stamps each event as it is posted.
    private let stopwatch: any Stopwatch

    // Events other than frames, oldest first.
    private var queue: [Stamped] = []

    // The latest frame `next()` hasn't taken yet.
    private var pendingFrame: StampedFrame?

    // The last kept frame's number, which the next one's is compared with.
    private var lastKeptFrame: FrameNumber?

    // The suspended `next()`, if any. Set only while `queue` is empty and
    // there is no pending frame it may take (one may wait while frames are
    // held); resumed exactly once, by `post(_:)`, `releaseFrames()` or
    // `close()`.
    private var waiter: CheckedContinuation<TimedEvent?, Never>?

    private var state = State.open

    private var frameFilter = FrameFilter.everyWindow

    // How many holds keep frames back; frames come out at zero.
    private var holds = 0

    // Whether frames wait until `releaseFrames()`.
    private var framesHeld: Bool {
        holds > 0
    }

    /// Whether a `next()` is suspended, waiting for an event. For tests.
    var hasWaiter: Bool {
        waiter != nil
    }

    /// An empty, open inbox that stamps events with `stopwatch`.
    public init(stopwatch: any Stopwatch) {
        self.stopwatch = stopwatch
    }

    /// Hands `event` to the waiting `next()`, or keeps it for the next
    /// call. A frame, including one in `.server(.frame(_:))`, replaces the
    /// one already waiting; a frame of a window not shown is dropped.
    /// Ignored after `close()`.
    public func post(_ event: ShowEvent) {
        let event = Self.normalised(event)
        guard state == .open else {
            return
        }

        if case .frame(let frame) = event {
            guard frameFilter.keeps(frame) else {
                return
            }

            countSkipped(before: frame)
        }

        let isFrame = if case .frame = event { true } else { false }
        if let waiter, !(isFrame && framesHeld) {
            self.waiter = nil
            waiter.resume(returning: TimedEvent(event: event, waited: .zero))
            return
        }

        let postedAt = stopwatch.now()
        guard case .frame(let frame) = event else {
            queue.append(Stamped(event: event, postedAt: postedAt))
            return
        }

        if pendingFrame != nil {
            counts.replaced += 1
        }
        pendingFrame = StampedFrame(frame: frame, postedAt: postedAt)
    }

    /// The oldest event other than a frame, else the pending frame unless
    /// frames are held, else the next event posted. `nil` once the inbox
    /// is closed, or when another `next()` is already waiting.
    public func next() async -> ShowEvent? {
        await nextTimed()?.event
    }

    /// What `next()` returns, with how long it waited in the inbox.
    public func nextTimed() async -> TimedEvent? {
        if let event = takeReady() {
            return event
        }

        guard state == .open, waiter == nil else {
            return nil
        }

        return await withCheckedContinuation { continuation in
            waiter = continuation
        }
    }

    /// Keeps frames back until a matching `releaseFrames()`, as while one
    /// is being written: `next()` hands out other events, and the newest
    /// frame waits.
    func holdFrames() {
        holds += 1
    }

    /// Ends one hold. Once none is left, frames come out again: a frame
    /// waiting goes to a waiting `next()`, or to the next call.
    func releaseFrames() {
        holds = max(holds - 1, 0)
        guard let waiter, let event = takeReady() else {
            return
        }

        self.waiter = nil
        waiter.resume(returning: event)
    }

    /// From now on keeps only frames of window `windowID`, or none when it
    /// is nil, as no window is shown. A waiting frame of another window is
    /// discarded now.
    func showFrames(of windowID: UInt32?) {
        frameFilter = windowID.map(FrameFilter.window) ?? .noWindow
        if let pending = pendingFrame, !frameFilter.keeps(pending.frame) {
            pendingFrame = nil
        }
    }

    /// Discards pending events, ends a waiting `next()` with `nil`, and
    /// makes every later `next()` return `nil`.
    public func close() {
        state = .closed
        queue.removeAll()
        pendingFrame = nil

        let waiter = self.waiter
        self.waiter = nil
        waiter?.resume(returning: nil)
    }

    // `event`, with a frame sent as a server message unwrapped to `.frame`,
    // so it can't bypass latest-wins and queue up behind a slow terminal.
    private static func normalised(_ event: ShowEvent) -> ShowEvent {
        guard case .server(.frame(let frame)) = event else {
            return event
        }

        return .frame(frame)
    }

    // Removes and returns the event `next()` should return now, if any,
    // with how long it waited.
    private func takeReady() -> TimedEvent? {
        if !queue.isEmpty {
            let stamped = queue.removeFirst()
            return TimedEvent(event: stamped.event, waited: stopwatch.now() - stamped.postedAt)
        }

        guard !framesHeld, let pending = pendingFrame else {
            return nil
        }

        pendingFrame = nil
        return TimedEvent(event: .frame(pending.frame), waited: stopwatch.now() - pending.postedAt)
    }

    // Adds the numbers the app skipped between the last kept frame and
    // `frame`, a kept one, when both are one window's and the number went
    // up; then remembers `frame`'s. The sums saturate rather than trap.
    private func countSkipped(before frame: Frame) {
        if let last = lastKeptFrame, last.windowID == frame.windowID,
            frame.sequence > last.sequence
        {
            let gap = Int(clamping: frame.sequence - last.sequence - 1)
            let (sum, overflow) = counts.skippedByApp.addingReportingOverflow(gap)
            counts.skippedByApp = overflow ? .max : sum
        }
        lastKeptFrame = FrameNumber(windowID: frame.windowID, sequence: frame.sequence)
    }
}
