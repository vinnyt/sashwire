import AppKit
import CoreGraphics
import SashwireAppCore
import SashwireCore

/// Finds System Settings' windows and macOS's permission alerts in the
/// window list. Owner PIDs, layers and bounds need no Screen Recording.
public struct SettingsWindowFinder: SettingsWindowFinding {
    private static let listOptions: CGWindowListOption = [
        .optionOnScreenOnly, .excludeDesktopElements,
    ]

    /// A finder that reads the running apps and the window list each time.
    public init() {}

    /// System Settings' windows, as `SettingsWindow.from` picks them out of
    /// the on-screen window list.
    public func settingsWindow() -> SettingsWindow {
        SettingsWindow.from(
            Self.entries(), settingsPID: Self.processID(of: SettingsWindow.appBundleID))
    }

    /// The permission alerts, as `PermissionAlert.frames` picks them out of
    /// the on-screen window list.
    public func permissionAlerts() -> [Rect] {
        PermissionAlert.frames(
            in: Self.entries(), alertPID: Self.processID(of: PermissionAlert.appBundleID))
    }

    // The process ID of the first running app with `bundleID`, if any.
    private static func processID(of bundleID: String) -> Int32? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .first?.processIdentifier
    }

    // Every on-screen window-list entry, read raw.
    private static func entries() -> [WindowListEntry] {
        let list = CGWindowListCopyWindowInfo(listOptions, kCGNullWindowID)
        guard let infos = list as? [[String: Any]] else {
            return []
        }

        return infos.compactMap(entry)
    }

    // One entry: owner PID, layer and bounds (window-list space: top-left
    // origin, y down). Nil without an owner PID or layer, which the window
    // list documents as always present.
    private static func entry(_ info: [String: Any]) -> WindowListEntry? {
        guard let ownerPID = info[kCGWindowOwnerPID as String] as? Int32,
            let layer = info[kCGWindowLayer as String] as? Int
        else {
            return nil
        }

        let bounds = (info[kCGWindowBounds as String] as? NSDictionary).flatMap {
            CGRect(dictionaryRepresentation: $0)
        }
        return WindowListEntry(ownerPID: ownerPID, layer: layer, bounds: bounds.map(Rect.init))
    }
}
