import SashwireAppCore
import SashwireCore
import Synchronization

/// A `SettingsRowReading` whose row a test sets.
public final class FakeSettingsRows: SettingsRowReading {
    private struct State {
        var row: SettingsRow?
        var scrolled: SettingsRow?
        var reads = 0
        var scrolls = 0
    }

    private let state = Mutex(State())

    /// No row until a test sets one.
    public init() {}

    /// How many times the row was read.
    public var reads: Int {
        state.withLock { $0.reads }
    }

    /// How many times the page was scrolled to the row.
    public var scrolls: Int {
        state.withLock { $0.scrolls }
    }

    /// Answers `row` from now on, and `scrolled`, if given, once the page
    /// was scrolled to it.
    public func set(_ row: SettingsRow?, scrolled: SettingsRow? = nil) {
        state.withLock { state in
            state.row = row
            state.scrolled = scrolled
        }
    }

    /// The row as set.
    public func row() async -> SettingsRow? {
        state.withLock { state in
            state.reads += 1
            return state.row
        }
    }

    /// Counts the call, and takes the scrolled row, if one was set.
    public func scrollToRow() async {
        state.withLock { state in
            state.scrolls += 1
            state.row = state.scrolled ?? state.row
        }
    }
}

/// A `RowRingShowing` that records where the ring is.
@MainActor
public final class FakeRowRing: RowRingShowing {
    /// Where the ring is, and on which window.
    public struct Place: Equatable, Sendable {
        /// What it is around, in AppKit space (bottom-left origin, y up).
        public let frame: Rect

        /// The window it lies on.
        public let windowID: UInt32

        /// A ring around `frame` on the window numbered `windowID`.
        public init(frame: Rect, windowID: UInt32) {
            self.frame = frame
            self.windowID = windowID
        }
    }

    /// The ring now; nil while it is hidden.
    public private(set) var place: Place?

    /// A ring that is hidden.
    public init() {}

    /// Moves the ring.
    public func show(around frame: Rect, above windowID: UInt32) {
        place = Place(frame: frame, windowID: windowID)
    }

    /// Hides the ring.
    public func hide() {
        place = nil
    }
}
