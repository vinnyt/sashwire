import CoreGraphics
import SashwireAppCore
import SashwireCore

/// Reads Sashwire.app's Screen Recording and Accessibility permissions.
/// It asks macOS for neither; nothing in Sashwire does.
public struct ScreenRecordingPermission: PermissionReading {
    /// A reader of the permissions as macOS reports them.
    public init() {}

    /// Whether macOS has granted Screen Recording now.
    public func screenRecording() -> Permission {
        CGPreflightScreenCaptureAccess() ? .granted : .denied
    }
}
