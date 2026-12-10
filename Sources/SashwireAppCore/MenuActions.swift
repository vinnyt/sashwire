import SashwireCore

/// What choosing one of the menu's action items does.
public enum MenuAction: Equatable, Sendable {
    /// Stops every share; each CLI is told sharing was stopped at the Mac.
    case stopAllSharing

    /// Turns the "Allow remote viewing" switch the other way.
    case allowRemoteViewing

    /// Turns opening at login the other way, or opens System Settings ›
    /// Login Items while the item awaits approval.
    case openAtLogin

    /// Links `/usr/local/bin/sashwire` to this copy's helper.
    case installCommandLineTool

    /// Shows Sparkle's window for the update waiting.
    case installUpdate

    /// Checks the feed for a newer Sashwire, in Sparkle's own window.
    case checkForUpdates

    /// Opens the About window, or brings it forward.
    case showAbout
}

/// Whether "Check for Updates…" and "Install Update X.Y.Z…" can be
/// chosen now.
public enum UpdatesAvailability: Equatable, Sendable {
    /// This build has a feed, and Sparkle can check it now.
    case available

    /// This build has no feed (a dev build), or Sparkle is busy with an
    /// update already.
    case unavailable
}

/// One of the menu's action items, as the menu draws it.
public struct MenuActionItem: Equatable, Sendable {
    /// What choosing it does.
    public let action: MenuAction

    /// Its text.
    public let title: String

    /// Whether it can be chosen.
    public let isEnabled: Bool

    /// Whether it shows a checkmark.
    public let isChecked: Bool
}

/// The menu's action items: the top one sits above the status lines, with
/// a separator below it; the upper ones sit between the share lines and
/// the permissions line, the lower ones between "Set Up Sashwire…" and
/// "Quit Sashwire".
///
///     About Sashwire…
///     ─────────────────
///     Not sharing
///     ─────────────────
///     Stop all sharing              enabled while anything is shared
///     ✓ Allow remote viewing        checked while allowed
///     Permissions: Screen ✓
///     Set Up Sashwire…
///     ✓ Open at Login               checked while enabled
///     Install Command-Line Tool…
///     Install Update 0.2.1…         while an update waits; enabled as below
///     Check for Updates…            enabled while updates are available
public enum MenuActions {
    static let stopAllTitle = "Stop all sharing"
    static let remoteViewingTitle = "Allow remote viewing"
    static let openAtLoginTitle = "Open at Login"
    static let installToolTitle = "Install Command-Line Tool…"
    static let checkForUpdatesTitle = "Check for Updates…"
    static let aboutTitle = "About Sashwire…"

    private static let installUpdatePrefix = "Install Update "
    private static let installUpdateSuffix = "…"

    /// About Sashwire…, always enabled.
    public static let top = [
        MenuActionItem(action: .showAbout, title: aboutTitle, isEnabled: true, isChecked: false)
    ]

    /// Stop all sharing, enabled only while `shareCount` is above zero,
    /// then Allow remote viewing, checked exactly while `remoteViewing`
    /// is allowed.
    public static func upper(shareCount: Int, remoteViewing: RemoteViewing) -> [MenuActionItem] {
        [
            MenuActionItem(
                action: .stopAllSharing, title: stopAllTitle, isEnabled: shareCount > 0,
                isChecked: false),
            MenuActionItem(
                action: .allowRemoteViewing, title: remoteViewingTitle, isEnabled: true,
                isChecked: remoteViewing == .allowed),
        ]
    }

    /// Open at Login, checked only while `loginItem` is enabled and always
    /// enabled, so an item macOS can't find can still be turned on, then
    /// Install Command-Line Tool…, then, only while `waitingUpdate` is
    /// set, Install Update X.Y.Z… for it, then Check for Updates…. The
    /// update items are enabled only while `updates` is available.
    public static func lower(
        loginItem: LoginItemStatus, updates: UpdatesAvailability, waitingUpdate: String?
    ) -> [MenuActionItem] {
        let canUpdate = updates == .available
        var items = [
            MenuActionItem(
                action: .openAtLogin, title: openAtLoginTitle, isEnabled: true,
                isChecked: loginItem == .enabled),
            MenuActionItem(
                action: .installCommandLineTool, title: installToolTitle, isEnabled: true,
                isChecked: false),
        ]
        if let waitingUpdate {
            items.append(
                MenuActionItem(
                    action: .installUpdate, title: installUpdateTitle(waitingUpdate),
                    isEnabled: canUpdate, isChecked: false))
        }
        items.append(
            MenuActionItem(
                action: .checkForUpdates, title: checkForUpdatesTitle, isEnabled: canUpdate,
                isChecked: false))
        return items
    }

    // "Install Update 0.2.1…", for the update waiting.
    static func installUpdateTitle(_ version: String) -> String {
        installUpdatePrefix + version + installUpdateSuffix
    }
}
