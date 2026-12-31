// The protocol `CatalogPlaces` uses to learn why a window isn't on the
// Mac's screen. SashwireMac adapts it to AppKit and Accessibility; tests
// use the fake in SashwireTestSupport.

/// Whether a window is minimised to the Dock, as Accessibility answers.
public enum MinimisedState: Equatable, Sendable {
    /// The window is minimised.
    case minimised

    /// The window isn't minimised.
    case notMinimised

    /// Accessibility couldn't say: the window wasn't found, or the read
    /// failed or timed out.
    case unknown
}

/// Reads why a window off screen isn't on the Mac's screen: whether its
/// app is hidden, and whether the window is minimised. Reads only; where
/// the window is gets decided by `CatalogPlaces`.
///
/// A list asks once for each app with titled windows off screen: whether
/// it is hidden, then, unless it is, `minimisedStates(of:)` for all those
/// windows, which reads the app's window list once. Each Accessibility
/// message waits at most the adapter's `messagingTimeout`: a hung app
/// fails that read after about one timeout, while a slow one costs that
/// read's messages, a few for each of the app's windows.
public protocol PlaceReading: Sendable {
    /// Whether the app with process ID `pid` is hidden; false when no such
    /// app runs.
    func isHidden(pid: Int32) async -> Bool

    /// Whether `target`'s window is minimised.
    func minimisedState(of target: FocusTarget) async -> MinimisedState

    /// Whether each of `targets`' windows, all of one app, is minimised,
    /// by window ID, from one read of the app's window list. A window that
    /// isn't found, or whose state can't be read, may be left out: it
    /// counts as `.unknown`.
    func minimisedStates(of targets: [FocusTarget]) async -> [UInt32: MinimisedState]
}

/// Brings a window here and sends it back: takes it out of the Dock and
/// puts it back there, and unhides and hides its app. Writes only:
/// `WindowBringer` decides what to change and when to send it back, and
/// waits for the window to come. A false result, or an app or window that
/// isn't found, is `.failed`.
public protocol WindowBringing: Sendable {
    /// Takes `target`'s window out of the Dock.
    func unminimise(_ target: FocusTarget) async -> AXStep

    /// Minimises `target`'s window to the Dock.
    func minimise(_ target: FocusTarget) async -> AXStep

    /// Unhides the app with process ID `pid`.
    func unhide(pid: Int32) async -> AXStep

    /// Hides the app with process ID `pid`.
    func hide(pid: Int32) async -> AXStep
}
