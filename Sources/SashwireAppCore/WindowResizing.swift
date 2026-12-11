import SashwireCore

/// Whether a window's size can be set, as Accessibility answers.
public enum WindowSizing: Equatable, Sendable {
    /// Its size can be set.
    case resizable

    /// Its size can't be set: a window of a fixed size.
    case fixed

    /// Accessibility couldn't say, as when the app didn't answer in time.
    case unknown
}

/// The shared window as Accessibility reports it.
public struct AXWindowFrame: Equatable, Sendable {
    /// The window's frame, in global points.
    public let frame: Rect

    /// Whether its size can be set.
    public let sizing: WindowSizing

    /// Whether it is in macOS's full-screen mode, on a Space of its own.
    public let isFullScreen: Bool

    /// A window at `frame`, sized as `sizing` says, in full screen or not.
    public init(frame: Rect, sizing: WindowSizing, isFullScreen: Bool) {
        self.frame = frame
        self.sizing = sizing
        self.isFullScreen = isFullScreen
    }
}

/// What a write to the shared window gave.
public enum WindowWrite: Equatable, Sendable {
    /// The window's frame, read again after the write.
    case frame(Rect)

    /// The window is gone: the window server no longer has it.
    case gone

    /// The window is there, but couldn't be found or read through
    /// Accessibility now, as when its app is busy.
    case unanswered
}

/// Reads, moves and resizes the shared window through Accessibility, to
/// fit it to its pane (`WindowFitter`). The window is the one a raise
/// would pick (`WindowMatching.raiseTarget`). Blocking calls belong on a
/// queue of their own, never on Swift's cooperative pool; each
/// Accessibility message waits at most the adapter's `messagingTimeout`.
/// SashwireMac adapts it; tests use a fake.
public protocol WindowResizing: Sendable {
    /// `target`'s window's frame, whether it can be resized, and whether
    /// it is in full screen; nil when the window isn't found or its frame
    /// can't be read.
    func frame(of target: FocusTarget) async -> AXWindowFrame?

    /// Moves `target`'s window to `frame`'s origin, then sets its size to
    /// `frame`'s, whatever the move gave, and reads its frame again: the
    /// app keeps the window within its own minimum and maximum sizes, which
    /// Accessibility doesn't report.
    func setFrame(_ frame: Rect, of target: FocusTarget) async -> WindowWrite

    /// Moves `target`'s window's top-left corner to `origin`, leaving its
    /// size, and reads its frame again.
    func setOrigin(_ origin: Point, of target: FocusTarget) async -> WindowWrite
}
