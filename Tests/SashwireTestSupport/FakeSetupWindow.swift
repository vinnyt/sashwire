import SashwireAppCore
import SashwireCore

/// A `SetupWindowShowing` that records every page it is given. A test acts
/// as the person would with `send(_:)`.
@MainActor
public final class FakeSetupWindow: SetupWindowShowing {
    /// One call of `present`: the page and how it came to the front.
    public struct Presentation: Equatable, Sendable {
        /// The page shown.
        public let page: SetupPage

        /// How the window came to the front.
        public let focus: SetupFocus
    }

    /// The window's frame, in AppKit space (bottom-left origin, y up); nil
    /// while it isn't on screen.
    public var frame: Rect?

    /// Every `present` call, in order.
    public private(set) var presented: [Presentation] = []

    /// Every page `update` was given, in order.
    public private(set) var updates: [SetupPage] = []

    /// Every origin `move` was given, in AppKit space (bottom-left origin,
    /// y up).
    public private(set) var moves: [Point] = []

    /// How many times `close()` was called.
    public private(set) var closeCount = 0

    // Where events go: the handler given to the last `present`.
    private var events: (@MainActor (SetupWindowEvent) -> Void)?

    /// A window at `frame`, in AppKit space (bottom-left origin, y up).
    public init(frame: Rect?) {
        self.frame = frame
    }

    /// Records the page and focus, and keeps `events` for `send(_:)`.
    public func present(
        _ page: SetupPage,
        focus: SetupFocus,
        events: @escaping @MainActor (SetupWindowEvent) -> Void
    ) {
        presented.append(Presentation(page: page, focus: focus))
        self.events = events
    }

    /// Records the page.
    public func update(_ page: SetupPage) {
        updates.append(page)
    }

    /// Records `origin` and moves `frame` there.
    public func move(to origin: Point) {
        moves.append(origin)
        frame = frame.map { Rect(origin: origin, size: $0.size) }
    }

    /// Counts the call. Sends no event.
    public func close() {
        closeCount += 1
    }

    /// Sends `event` as the person would: a button press or closing the
    /// window. Does nothing before the first `present`.
    public func send(_ event: SetupWindowEvent) {
        events?(event)
    }
}
