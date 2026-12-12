import SashwireCore

/// The frames the inbox keeps: which windows' frames it keeps, and the newest
/// frame of each, waiting in the order their slots were filled.
///
/// Each window has one slot, so a busy window's frames replace only its
/// own and can't starve another's. With frame n of window w as w:n,
///
///     store: 42:1, 41:2, 42:3  ->  takeFirst: 42:3, 41:2
///
/// Until the first `keep(only:)`, every window's frames are kept. The
/// numbers the app skipped are counted per window, against the window's
/// last kept frame; a window no longer kept has its numbers forgotten, so
/// once kept again it counts from its new frames.
struct FrameSlots {
    // Which windows' frames are kept.
    private enum FrameFilter {
        // Every window's: `keep(only:)` wasn't called yet.
        case everyWindow

        // Only the windows with these ids'; none when it is empty.
        case windows(Set<UInt32>)

        // Whether `frame` is kept.
        func keeps(_ frame: Frame) -> Bool {
            switch self {
            case .everyWindow:
                true
            case .windows(let ids):
                ids.contains(frame.windowID)
            }
        }
    }

    // A frame and the stopwatch's reading when it was posted.
    private struct StampedFrame {
        let frame: Frame
        let postedAt: Duration
    }

    /// The frames replaced in a slot, and the numbers the app skipped, so
    /// far.
    private(set) var counts = InboxCounts(replaced: 0, skippedByApp: 0)

    private var frameFilter = FrameFilter.everyWindow

    // The waiting frames, at most one per window, oldest slot first.
    private var waiting: [StampedFrame] = []

    // Each kept window's last kept frame number, which its next one's is
    // compared with.
    private var lastSequences: [UInt32: UInt64] = [:]

    /// Whether no frame waits.
    var isEmpty: Bool {
        waiting.isEmpty
    }

    /// From now on keeps only frames of the windows `windowIDs` names, none
    /// when it is empty. Other windows' waiting frames are dropped, uncounted,
    /// and their numbers forgotten.
    mutating func keep(only windowIDs: Set<UInt32>) {
        frameFilter = .windows(windowIDs)
        waiting.removeAll { !windowIDs.contains($0.frame.windowID) }
        lastSequences = lastSequences.filter { windowIDs.contains($0.key) }
    }

    /// Whether `frame` is kept. If so, counts the numbers its window skipped
    /// before it and remembers its number.
    mutating func admit(_ frame: Frame) -> Bool {
        guard frameFilter.keeps(frame) else {
            return false
        }

        countSkipped(before: frame)
        return true
    }

    /// Puts `frame`, an admitted one posted at `postedAt`, in its window's
    /// slot. A frame already there is replaced, and counted; an empty slot
    /// goes behind the others.
    mutating func store(_ frame: Frame, postedAt: Duration) {
        let stamped = StampedFrame(frame: frame, postedAt: postedAt)
        guard let index = waiting.firstIndex(where: { $0.frame.windowID == frame.windowID }) else {
            waiting.append(stamped)
            return
        }

        counts.replaced += 1
        waiting[index] = stamped
    }

    /// Removes and returns the frame of the oldest slot, with when it was
    /// posted; `nil` when none waits.
    mutating func takeFirst() -> (frame: Frame, postedAt: Duration)? {
        guard !isEmpty else {
            return nil
        }

        let first = waiting.removeFirst()
        return (first.frame, first.postedAt)
    }

    /// Drops every waiting frame, uncounted.
    mutating func removeAll() {
        waiting.removeAll()
    }

    // Adds the numbers the app skipped between its window's last kept frame
    // and `frame`, a kept one, when the number went up; then remembers
    // `frame`'s. The sum saturates rather than trap.
    private mutating func countSkipped(before frame: Frame) {
        if let last = lastSequences[frame.windowID], frame.sequence > last {
            let gap = Int(clamping: frame.sequence - last - 1)
            let (sum, overflow) = counts.skippedByApp.addingReportingOverflow(gap)
            counts.skippedByApp = overflow ? .max : sum
        }
        lastSequences[frame.windowID] = frame.sequence
    }
}
