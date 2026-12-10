/// A macOS permission Sashwire.app needs. Raw values appear in logs and
/// never change.
public enum PermissionKind: String, CaseIterable, Equatable, Sendable {
    /// Screen Recording, needed to capture windows.
    case screenRecording

    /// Accessibility, needed to post input and raise windows.
    case accessibility
}

/// Whether this build sends input to shared windows.
public enum InputSupport: Equatable, Sendable {
    /// Sashwire.app can post keys and clicks, but the CLI doesn't send
    /// them yet: setup hides the Accessibility step, the menu shows no
    /// Input mark, and nothing asks macOS for Accessibility.
    case unavailable

    /// The CLI sends keys and clicks too: Accessibility is set up and
    /// shown like Screen Recording.
    case available

    /// The one switch for input: on since the CLI began sending input,
    /// which came after the permission setup.
    public static let current: InputSupport = .available
}
