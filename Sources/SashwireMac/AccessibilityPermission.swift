import ApplicationServices
import SashwireAppCore
import SashwireCore

extension ScreenRecordingPermission {
    /// Whether macOS lets Sashwire.app post input and raise windows.
    /// Reading never asks macOS for it.
    public func accessibility() -> Permission {
        AXIsProcessTrusted() ? .granted : .denied
    }
}
