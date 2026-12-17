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
