import SashwireCore

// The protocols setup uses to reach macOS, and the values they carry.
// SashwireMac adapts them to the system; tests use the fakes in
// SashwireTestSupport.

/// The screens, as AppKit reports them: points, bottom-left origin of the
/// primary screen, y up.
public struct ScreenLayout: Equatable, Sendable {
    /// The primary screen's full frame height, menu bar included (not its
    /// visible frame's), which turns window-list y (top-left origin, y
    /// down) into AppKit y.
    public let primaryHeight: Double

    /// Each screen's visible frame (without the menu bar and Dock), in
    /// AppKit space: bottom-left origin, y up. The primary screen first.
    public let visibleFrames: [Rect]

    /// The layout of screens whose visible frames are `visibleFrames`, the
    /// primary one `primaryHeight` points tall.
    public init(primaryHeight: Double, visibleFrames: [Rect]) {
        self.primaryHeight = primaryHeight
        self.visibleFrames = visibleFrames
    }
}

/// One entry of the window list (`CGWindowListCopyWindowInfo`), read raw.
public struct WindowListEntry: Equatable, Sendable {
    /// The process that owns the window.
    public let ownerPID: Int32

    /// The window's layer: 0 for ordinary app windows.
    public let layer: Int

    /// Where the window is, in window-list space (points, top-left origin
    /// of the primary screen, y down); nil when the entry has none.
    public let bounds: Rect?

    /// The entry as read.
    public init(ownerPID: Int32, layer: Int, bounds: Rect?) {
        self.ownerPID = ownerPID
        self.layer = layer
        self.bounds = bounds
    }
}

/// System Settings' windows on screen now.
public enum SettingsWindow: Equatable, Sendable {
    /// System Settings isn't running.
    case closed

    /// System Settings runs; these are its on-screen layer-0 windows, in
    /// window-list space (top-left origin, y down). Empty while none is on
    /// screen.
    case open([Rect])

    /// System Settings' bundle ID, which finds its process.
    public static let appBundleID = "com.apple.systempreferences"

    // The window-list layer of ordinary app windows; menus and the menu
    // bar sit on others.
    private static let appWindowLayer = 0

    /// System Settings' windows among `entries`: nil `settingsPID` means it
    /// isn't running; otherwise the bounds of its layer-0 entries (entries
    /// without bounds are skipped).
    public static func from(_ entries: [WindowListEntry], settingsPID: Int32?) -> SettingsWindow {
        guard let settingsPID else {
            return .closed
        }

        let owned = entries.filter { $0.ownerPID == settingsPID && $0.layer == appWindowLayer }
        return .open(owned.compactMap(\.bounds))
    }
}

/// The alert macOS shows when an app asks for a permission.
public enum PermissionAlert {
    /// The bundle ID of the process that shows it, which finds it.
    public static let appBundleID = "com.apple.accessibility.universalAccessAuthWarn"

    /// The alerts' bounds among `entries`, in window-list space; none when
    /// `alertPID` is nil, as the process isn't running.
    public static func frames(in entries: [WindowListEntry], alertPID: Int32?) -> [Rect] {
        SettingsWindow.from(entries, settingsPID: alertPID).bounds
    }
}

/// Finds System Settings' windows and macOS's permission alerts.
public protocol SettingsWindowFinding: Sendable {
    /// The permission alerts on screen now, in window-list space (top-left
    /// origin, y down).
    func permissionAlerts() -> [Rect]

    /// System Settings' windows on screen now.
    func settingsWindow() -> SettingsWindow
}

/// The drag helper: a small floating panel showing Sashwire's icon, which
/// the person drags into System Settings' list.
@MainActor
public protocol DragHelperShowing {
    /// The panel's size, in points.
    var size: Size { get }

    /// The screens now.
    func layout() -> ScreenLayout

    /// Shows `text` beside the icon from now on, which can change `size`.
    /// Called before the first `show`.
    func explain(_ text: HelperText)

    /// Shows the panel with its bottom-left corner at `origin`, in AppKit
    /// space (bottom-left origin, y up), without taking focus. `onClose`
    /// runs only when the person closes the panel. Called while shown, it
    /// moves the same panel and replaces `onClose`.
    func show(at origin: Point, onClose: @escaping @MainActor () -> Void)

    /// Moves the panel's bottom-left corner to `origin`, in AppKit space
    /// (bottom-left origin, y up).
    func move(to origin: Point)

    /// Closes the panel. Never runs the `onClose` given to `show`.
    func close()
}

/// Asks macOS for a permission.
public protocol PermissionAsking: Sendable {
    /// Asks for Screen Recording, without waiting for the answer. macOS
    /// then lists Sashwire.app on the permission's page, switched off, and
    /// shows its alert if Sashwire hasn't asked before.
    func askForScreenRecording()
}

/// Opens System Settings.
public protocol SettingsOpening: Sendable {
    /// Opens System Settings at `pane`.
    func open(_ pane: SettingsPane)
}

/// Where a Remote Login probe connects, and how long it waits.
public enum RemoteLoginCheck {
    /// This Mac, over loopback.
    public static let host = "127.0.0.1"

    /// The SSH port.
    public static let port: UInt16 = 22

    /// How long the connection may take before the probe gives up.
    public static let timeout: Duration = .seconds(1)
}

/// Checks whether something on this Mac accepts SSH connections.
public protocol RemoteLoginProbing: Sendable {
    /// `.accepted` only when a TCP connection to `RemoteLoginCheck.host`
    /// on `RemoteLoginCheck.port` completes within
    /// `RemoteLoginCheck.timeout`; otherwise `.notAccepted`.
    func probe() async -> RemoteLoginProbe
}

/// Keeps setup's record between launches.
public protocol SetupMemory: Sendable {
    /// The record as last saved, or `SetupRecord.fresh`.
    func load() -> SetupRecord

    /// Keeps `record` for later launches.
    func save(_ record: SetupRecord)

    /// Whether a record was ever saved here, by this release or an
    /// earlier one, such as 0.1.0.
    func wasSaved() -> Bool
}

/// Quits Sashwire.app so that it can open again.
@MainActor
public protocol AppRelaunching {
    /// Starts `command` (an executable's path, then its arguments) and
    /// doesn't wait for it. Throws when it can't start.
    func spawn(_ command: [String]) throws

    /// Quits Sashwire.app the normal way.
    func quit()
}

/// What the person did in the setup window.
public enum SetupWindowEvent: Equatable, Sendable {
    /// Pressed a button.
    case chose(SetupAction)

    /// The person closed the window. `SetupWindowShowing.close()` sends
    /// no `.closed`.
    case closed
}

/// The setup window.
@MainActor
public protocol SetupWindowShowing {
    /// The window's frame while it is on screen, in AppKit space
    /// (bottom-left origin, y up); nil otherwise.
    var frame: Rect? { get }

    /// Shows `page` and orders the window front as `focus` says. What the
    /// person does from now on goes to `events`.
    func present(
        _ page: SetupPage,
        focus: SetupFocus,
        events: @escaping @MainActor (SetupWindowEvent) -> Void
    )

    /// Shows `page` in the window as it is: its order and focus don't
    /// change.
    func update(_ page: SetupPage)

    /// Moves the window's bottom-left corner to `origin`, in AppKit space
    /// (bottom-left origin, y up). Its order and focus don't change.
    func move(to origin: Point)

    /// Closes the window. Sends no `.closed`.
    func close()
}

/// Everything setup reaches macOS through, and the facts it starts from.
public struct SetupDependencies {
    /// Reads the Screen Recording and Accessibility permissions.
    public let permissions: any PermissionReading

    /// Opens System Settings' pages.
    public let settings: any SettingsOpening

    /// Asks macOS for Screen Recording.
    public let asking: any PermissionAsking

    /// Finds System Settings' windows, which the drag helper sits beside,
    /// and macOS's permission alerts.
    public let settingsWindows: any SettingsWindowFinding

    /// Checks whether Remote Login is on.
    public let remoteLogin: any RemoteLoginProbing

    /// Keeps what setup remembers between launches.
    public let memory: any SetupMemory

    /// Quits Sashwire.app and opens it again.
    public let relauncher: any AppRelaunching

    /// The setup window.
    public let window: any SetupWindowShowing

    /// The drag helper.
    public let helper: any DragHelperShowing

    /// What points at Sashwire's row in System Settings.
    public let pointing: RowPointing

    /// How setup waits between polls while the window is open.
    public let sleeper: any PollSleeper

    /// This Mac and this copy of Sashwire.app.
    public let host: HostFacts

    /// Whether this build sends input, which decides whether setup shows
    /// Accessibility.
    public let input: InputSupport

    /// Install Command-Line Tool…'s installer: the command-line tool's
    /// step reads what it would do, and Install… runs it.
    public let tool: ToolInstaller

    /// Dependencies for the setup coordinator.
    public init(
        permissions: any PermissionReading,
        settings: any SettingsOpening,
        asking: any PermissionAsking,
        settingsWindows: any SettingsWindowFinding,
        remoteLogin: any RemoteLoginProbing,
        memory: any SetupMemory,
        relauncher: any AppRelaunching,
        window: any SetupWindowShowing,
        helper: any DragHelperShowing,
        pointing: RowPointing,
        sleeper: any PollSleeper,
        host: HostFacts,
        input: InputSupport,
        tool: ToolInstaller
    ) {
        self.permissions = permissions
        self.settings = settings
        self.asking = asking
        self.settingsWindows = settingsWindows
        self.remoteLogin = remoteLogin
        self.memory = memory
        self.relauncher = relauncher
        self.window = window
        self.helper = helper
        self.pointing = pointing
        self.sleeper = sleeper
        self.host = host
        self.input = input
        self.tool = tool
    }
}
