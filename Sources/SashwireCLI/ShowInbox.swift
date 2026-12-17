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

    /// When the terminal read behind an input event returned, a stopwatch
    /// reading; nil unless the event was posted with `post(_:readAt:)`.
    public let readAt: Duration?

    /// `event`, which waited `waited`, and was read at `readAt`.
    public init(event: ShowEvent, waited: Duration, readAt: Duration? = nil) {
        self.event = event
        self.waited = waited
        self.readAt = readAt
    }
}

/// Frames the inbox never handed out, counted since it was made.
public struct InboxCounts: Equatable, Sendable {
    /// Frames replaced by a newer one of their window before `next()` took
    /// them. Frames discarded by `close()` or as a window's not shown
    /// aren't counted.
    public var replaced: Int

    /// Frames the app numbered but that never arrived: gaps in the
    /// sequence numbers of one window's kept frames, counted per window. A
    /// frame whose number doesn't go up, as a new share's first frame,
    /// starts its window's count again. A window no longer shown is
    /// forgotten: shown again, it counts from its new frames.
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
/// Frames are lossy: each window has one slot, where a new frame replaces
/// the one not yet taken, so a slow terminal only ever has each window's
/// latest frame waiting, and a busy window can't starve another. Every
/// other event is kept, in order, and comes out before the waiting
/// frames, which come out in the order their slots were filled:
///
///     post: frame 1, frame 2, input "q"  ->  next: input "q", frame 2
///
/// This holds however a frame arrives: `.server(.frame(f))` is posted as
/// `.frame(f)`, so `next()` only ever returns frames as `.frame`.
///
/// Once `showFrames(of:)` names the windows shown, frames of any other
/// window, such as the last of a share that was replaced, are dropped as
/// they are posted; with no window shown, every frame is. A window no
/// longer shown loses its waiting frame and has its frame numbers
/// forgotten. Until the first call, every frame is kept.
///
/// While a frame is being written, `holdFrames()` keeps frames back: other
/// events still come out, and each window's newest frame waits until
/// `releaseFrames()`, replacing older ones as usual. Holds add up: frames
/// come out once each hold is released.
///
/// Each event is stamped with `Stopwatch.now()` when it is posted, so
/// `nextTimed()` can say how long it waited; `counts` says how many frames
/// were never handed out, with gaps in frame numbers counted per window.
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

    // An event and the stopwatch's reading when it was posted.
    private struct Stamped {
        let event: ShowEvent
        let postedAt: Duration
        let readAt: Duration?
    }

    /// The frames never handed out so far.
    public var counts: InboxCounts {
        slots.counts
    }

    // Stamps each event as it is posted.
    private let stopwatch: any Stopwatch

    // Events other than frames, oldest first.
    private var queue: [Stamped] = []

    // The frames `next()` hasn't taken yet, and which windows' it keeps.
    private var slots = FrameSlots()

    // The suspended `next()`, if any. Set only while `queue` is empty and
    // there is no waiting frame it may take (some may wait while frames are
    // held); resumed exactly once, by `post(_:)`, `releaseFrames()` or
    // `close()`.
    private var waiter: CheckedContinuation<TimedEvent?, Never>?

    private var state = State.open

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
    /// call. A frame, including one in `.server(.frame(_:))`, replaces its
    /// window's one already waiting; a frame of a window not shown is
    /// dropped. Ignored after `close()`.
    public func post(_ event: ShowEvent) {
        post(event, readAt: nil)
    }

    /// `post(_:)` for an event read from the terminal at `readAt`, a
    /// stopwatch reading: the event comes out carrying it.
    public func post(_ event: ShowEvent, readAt: Duration) {
        post(event, readAt: Optional(readAt))
    }

    // Posts `event`, which carries `readAt` out if it has one.
    private func post(_ event: ShowEvent, readAt: Duration?) {
        let event = Self.normalised(event)
        guard state == .open else {
            return
        }

        if case .frame(let frame) = event, !slots.admit(frame) {
            return
        }

        let isFrame = if case .frame = event { true } else { false }
        if let waiter, !(isFrame && framesHeld) {
            self.waiter = nil
            waiter.resume(returning: TimedEvent(event: event, waited: .zero, readAt: readAt))
            return
        }

        let postedAt = stopwatch.now()
        guard case .frame(let frame) = event else {
            queue.append(Stamped(event: event, postedAt: postedAt, readAt: readAt))
            return
        }

        slots.store(frame, postedAt: postedAt)
    }

    /// The oldest event other than a frame, else the frame of the oldest
    /// slot unless frames are held, else the next event posted. `nil` once
    /// the inbox is closed, or when another `next()` is already waiting.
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
    /// is being written: `next()` hands out other events, and each window's
    /// newest frame waits.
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

    /// From now on keeps only frames of the windows `windowIDs` names, or
    /// none when it is empty, as no window is shown. A waiting frame of
    /// another window is discarded now, and that window's frame numbers
    /// are forgotten.
    func showFrames(of windowIDs: Set<UInt32>) {
        slots.keep(only: windowIDs)
    }

    /// Discards pending events, ends a waiting `next()` with `nil`, and
    /// makes every later `next()` return `nil`.
    public func close() {
        state = .closed
        queue.removeAll()
        slots.removeAll()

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
            return TimedEvent(
                event: stamped.event, waited: stopwatch.now() - stamped.postedAt,
                readAt: stamped.readAt)
        }

        guard !framesHeld, let taken = slots.takeFirst() else {
            return nil
        }

        return TimedEvent(event: .frame(taken.frame), waited: stopwatch.now() - taken.postedAt)
    }
}
