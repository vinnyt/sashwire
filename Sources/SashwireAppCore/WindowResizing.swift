import SashwireCore

/// The shared window's frame as Accessibility reports it.
public struct AXWindowFrame: Equatable, Sendable {
    /// The window's frame, in global points.
    public let frame: Rect

    /// Whether its size can be set: false for a window of a fixed size.
    public let isResizable: Bool

    /// A window at `frame`, resizable or not.
    public init(frame: Rect, isResizable: Bool) {
        self.frame = frame
        self.isResizable = isResizable
    }
}

/// Reads, moves and resizes the shared window through Accessibility, to
/// fit it to its pane (`WindowFitter`). The window is the one a raise
/// would pick (`WindowMatching.raiseTarget`). Blocking calls belong on a
/// queue of their own, never on Swift's cooperative pool; each
/// Accessibility message waits at most the adapter's `messagingTimeout`.
/// SashwireMac adapts it; tests use a fake.
public protocol WindowResizing: Sendable {
    /// `target`'s window's frame, and whether it can be resized; nil when
    /// the window isn't found or its frame can't be read.
    func frame(of target: FocusTarget) async -> AXWindowFrame?

    /// Moves `target`'s window to `frame`'s origin, then sets its size to
    /// `frame`'s, whatever the move gave, and reads its frame again: the
    /// app keeps the window within its own minimum and maximum sizes, which
    /// Accessibility doesn't report. Nil when the window isn't found or its
    /// frame can't be read.
    func setFrame(_ frame: Rect, of target: FocusTarget) async -> Rect?
}
