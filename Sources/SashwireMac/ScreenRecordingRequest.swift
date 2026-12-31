import CoreGraphics
import SashwireAppCore

/// Asks macOS for Screen Recording.
public struct ScreenRecordingRequest: PermissionAsking {
    /// A request to make when setup needs it.
    public init() {}

    /// Asks. The result only says whether macOS has granted it already,
    /// which setup reads for itself.
    public func askForScreenRecording() {
        _ = CGRequestScreenCaptureAccess()
    }
}
