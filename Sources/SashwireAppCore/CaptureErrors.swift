/// Why listing the windows that can be captured failed.
public enum CatalogError: Error, Equatable, Sendable {
    /// Sashwire.app lacks the Screen Recording permission.
    case permissionMissing

    /// ScreenCaptureKit failed for another reason.
    case failed

    /// ScreenCaptureKit's error code when the user declined capture
    /// (`SCStreamError.Code.userDeclined`), which is what a missing Screen
    /// Recording permission gives.
    public static let userDeclinedCode = -3801

    /// The error for a ScreenCaptureKit error code: `.permissionMissing`
    /// for `userDeclinedCode`, otherwise `.failed`.
    public init(streamErrorCode: Int) {
        self = streamErrorCode == Self.userDeclinedCode ? .permissionMissing : .failed
    }
}

/// Why capturing a window failed.
public enum CaptureError: Error, Equatable, Sendable {
    /// Sashwire.app lacks the Screen Recording permission.
    case permissionMissing

    /// No listable window has the requested ID.
    case noSuchWindow

    /// Capture failed for another reason.
    case failed

    /// The capture error with the same meaning as `error`, for a capture
    /// that failed reading the windows: `.permissionMissing` for
    /// `.permissionMissing`, otherwise `.failed`.
    public init(_ error: CatalogError) {
        switch error {
        case .permissionMissing:
            self = .permissionMissing
        case .failed:
            self = .failed
        }
    }
}
