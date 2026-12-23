import SashwireCore

/// A window in ScreenCaptureKit's shareable content, as the capture
/// adapter reports it. The strings come from the window's app, which may
/// be hostile.
public struct CatalogWindow: Equatable, Sendable {
    /// The window's ID.
    public let id: UInt32

    /// The window's layer. Ordinary app windows are on layer 0; menus,
    /// the Dock and overlays sit higher.
    public let layer: Int

    /// The process ID of the app that owns the window.
    public let appPID: Int32

    /// The owning app's bundle identifier.
    public let bundleID: String

    /// The owning app's name.
    public let appName: String

    /// The window's title, or nil when it has none.
    public let title: String?

    /// The window's frame, in global display points.
    public let frame: Rect

    /// Whether the window is on screen: not minimised, hidden or on
    /// another Space.
    public let isOnScreen: Bool

    /// A catalog entry for window `id`.
    public init(
        id: UInt32,
        layer: Int,
        appPID: Int32,
        bundleID: String,
        appName: String,
        title: String?,
        frame: Rect,
        isOnScreen: Bool
    ) {
        self.id = id
        self.layer = layer
        self.appPID = appPID
        self.bundleID = bundleID
        self.appName = appName
        self.title = title
        self.frame = frame
        self.isOnScreen = isOnScreen
    }
}

/// Which windows Sashwire.app lists, and so can show.
///
/// A window is listed when it is an ordinary window (layer 0) on screen,
/// its app is not Sashwire itself, its origin is finite, and each side is
/// at least `minimumSide` points and fits the wire's `UInt32`. At most
/// `WireLimits.maxListWindows` windows are listed, the first in catalog
/// order.
public enum CatalogFilter {
    /// Smallest width and height, in points, of a listed window. Smaller
    /// windows are status items and helper windows, not documents.
    public static let minimumSide = 40.0

    // The layer of ordinary app windows.
    private static let normalLayer = 0

    /// The apps with listable windows in `catalog`, leaving out the app
    /// `ownBundleID`, sorted by name ignoring case (then process ID). Each
    /// app's windows keep catalog order; a window without a title gets an
    /// empty one.
    ///
    /// Strings are cut to `WireLimits.maxStringBytes` UTF-8 bytes, and
    /// further when needed so that `.listReply` of the result always fits
    /// `WireLimits.maxControlBytes`, whatever request id it names, as the
    /// real encoder measures it: titles first, evenly; app names and
    /// bundle IDs only if titles alone can't make room. Windows are never
    /// dropped for size. Each app is marked as `control` says of its bundle
    /// ID.
    public static func apps(
        from catalog: [CatalogWindow],
        excludingBundleID ownBundleID: String,
        control: (String) -> Permission = { _ in .granted }
    ) -> [AppEntry] {
        let listed = catalog.lazy
            .compactMap { window in
                listedEntry(for: window, excluding: ownBundleID).map { (window, $0) }
            }
            .prefix(WireLimits.maxListWindows)

        var groups: [Int32: AppGroup] = [:]
        for (window, entry) in listed {
            groups[window.appPID, default: AppGroup(owner: window)].windows.append(entry)
        }

        let entries = groups.values.map { $0.entry(control: control($0.owner.bundleID)) }
        return fittedToControlMessage(entries.sorted(by: isOrderedBefore))
    }

    /// The window `id` in `catalog` if it passes the same per-window rules
    /// as `apps(from:excludingBundleID:)`; otherwise nil. It ignores the
    /// `WireLimits.maxListWindows` cap, so it also finds a window past it.
    public static func window(
        _ id: UInt32,
        in catalog: [CatalogWindow],
        excludingBundleID ownBundleID: String
    ) -> CatalogWindow? {
        catalog.first { window in
            window.id == id && listedEntry(for: window, excluding: ownBundleID) != nil
        }
    }

    // The entry `window` is listed with, or nil when it isn't listable.
    private static func listedEntry(
        for window: CatalogWindow,
        excluding ownBundleID: String
    ) -> WindowEntry? {
        guard window.layer == normalLayer, window.isOnScreen, window.bundleID != ownBundleID,
            let size = listedSize(of: window.frame)
        else {
            return nil
        }

        let title = WireLimits.clampedForWire(window.title ?? "")
        return WindowEntry(id: window.id, title: title, width: size.width, height: size.height)
    }

    // The size a window is listed with: its points rounded to whole
    // numbers. Nil when the origin isn't finite, or a side is under
    // `minimumSide` or doesn't fit a `UInt32` (NaN, infinite or absurd).
    private static func listedSize(of frame: Rect) -> (width: UInt32, height: UInt32)? {
        guard frame.origin.x.isFinite, frame.origin.y.isFinite,
            frame.size.width >= minimumSide, frame.size.height >= minimumSide,
            let width = UInt32(exactly: frame.size.width.rounded()),
            let height = UInt32(exactly: frame.size.height.rounded())
        else {
            return nil
        }

        return (width, height)
    }

    // By name ignoring case, then by process ID, so the order is stable.
    private static func isOrderedBefore(_ lhs: AppEntry, _ rhs: AppEntry) -> Bool {
        let left = lhs.name.lowercased()
        let right = rhs.name.lowercased()
        guard left == right else {
            return left < right
        }

        return lhs.pid < rhs.pid
    }
}

// One app's listed windows, in catalog order. Its first window, `owner`,
// gives the app's process ID, bundle ID and name.
private struct AppGroup {
    let owner: CatalogWindow
    var windows: [WindowEntry] = []

    func entry(control: Permission) -> AppEntry {
        AppEntry(
            pid: owner.appPID,
            bundleID: WireLimits.clampedForWire(owner.bundleID),
            name: WireLimits.clampedForWire(owner.appName),
            windows: windows,
            control: control
        )
    }
}
