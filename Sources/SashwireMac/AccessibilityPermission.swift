import ApplicationServices
import SashwireAppCore
import SashwireCore

extension ScreenRecordingPermission {
    /// Which apps macOS lets Sashwire.app post input to and raise windows
    /// of. Reading never asks macOS for it.
    public func reach() -> ControlReach {
        ControlReach(trusted: AXIsProcessTrusted(), allApps: AppCheck.everyApp())
    }

    /// Whether macOS lets Sashwire.app control the app `bundleID`: as one
    /// of every app, or as one the person chose and set to Always.
    public func control(of bundleID: String) -> Permission {
        switch AppCheck.trust(in: bundleID) {
        case .unavailable:
            AXIsProcessTrusted() ? .granted : .denied
        case .trusted:
            .granted
        case .untrusted:
            .denied
        }
    }
}

// macOS 27.3's checks for control of one app or of every app. There,
// `AXIsProcessTrusted` is true once the person allows even one. Their two
// constants are looked up at run time, not linked: older macOS doesn't
// have them, nor does the SDK of Xcode 27.2, which CI builds with.
private enum AppCheck {
    private static let targetKey = constant("kAXTrustedCheckOptionTargetBundleIdentifier")
    private static let allApps = constant("kAXTrustedCheckTargetAllApplications")

    static func everyApp() -> AllAppsTrust {
        allApps.map(trust) ?? .unavailable
    }

    // Whether Sashwire.app may control `target`, a bundle ID or `allApps`.
    static func trust(in target: String) -> AllAppsTrust {
        guard let targetKey else {
            return .unavailable
        }

        let options = [targetKey: target] as CFDictionary
        return AXIsProcessTrustedWithOptions(options) ? .trusted : .untrusted
    }

    // The value of the `CFStringRef` constant `name`; nil when no loaded
    // image has it.
    private static func constant(_ name: String) -> String? {
        // dlfcn.h's `RTLD_DEFAULT`, a macro Swift can't import: search
        // every loaded image.
        let defaultSearch = UnsafeMutableRawPointer(bitPattern: -2)
        guard let symbol = dlsym(defaultSearch, name) else {
            return nil
        }

        return symbol.assumingMemoryBound(to: CFString?.self).pointee as String?
    }
}
