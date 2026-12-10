import AppKit
import CoreGraphics
import SashwireAppCore
import SashwireCore

/// Finds System Settings' windows in the window list. Owner PIDs, layers
/// and bounds need no Screen Recording.
public struct SettingsWindowFinder: SettingsWindowFinding {
    private static let listOptions: CGWindowListOption = [
        .optionOnScreenOnly, .excludeDesktopElements,
    ]

    /// A finder that reads the running apps and the window list each time.
    public init() {}

    /// System Settings' windows, as `SettingsWindow.from` picks them out of
    /// the on-screen window list.
    public func settingsWindow() -> SettingsWindow {
        SettingsWindow.from(Self.entries(), settingsPID: Self.settingsPID())
    }

    // The process ID of the first running System Settings, if any.
    private static func settingsPID() -> Int32? {
        NSRunningApplication.runningApplications(
            withBundleIdentifier: SettingsWindow.appBundleID
        ).first?.processIdentifier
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
