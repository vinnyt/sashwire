/// Where a listed window is when it isn't on the Mac's screen. Every case
/// is part of the wire: a reader that meets an unknown one treats the
/// message as malformed, so no case may be removed.
public enum WindowPlace: String, Codable, Equatable, Sendable, CaseIterable {
    /// Minimised to the Dock.
    case dock

    /// Its app is hidden.
    case hiddenApp

    /// On another Space or in full screen, or off screen for a reason
    /// Sashwire can't tell.
    case otherSpace
}

/// The person agreed, in the pane's ask, that the show may bring the
/// window onto the Mac's screen.
public enum BringHere: String, Codable, Equatable, Sendable {
    /// The person agreed.
    case agreed
}
