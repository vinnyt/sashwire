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

    /// Where the window is when it isn't on screen; nil means on screen.
    /// The capture adapter says only `.otherSpace` for every window off
    /// screen; `CatalogPlaces` tells the Dock and hidden apps apart.
    public let place: WindowPlace?

    /// Whether the window is on screen: not minimised, hidden or on
    /// another Space.
    public var isOnScreen: Bool {
        place == nil
    }

    /// A catalog entry for window `id`, on screen unless `place` says
    /// where it is.
    public init(
        id: UInt32,
        layer: Int,
        appPID: Int32,
        bundleID: String,
        appName: String,
        title: String?,
        frame: Rect,
        place: WindowPlace? = nil
    ) {
        self.id = id
        self.layer = layer
        self.appPID = appPID
        self.bundleID = bundleID
        self.appName = appName
        self.title = title
        self.frame = frame
        self.place = place
    }
}

/// Which windows Sashwire.app lists, and so can show.
///
/// A window is a candidate when it is an ordinary window (layer 0), its
/// app is not Sashwire itself, its origin is finite, each side is at least
/// `minimumSide` points and fits the wire's `UInt32`, and, when it is off
/// screen, its title isn't blank (`TerminalText.isBlank(_:)`). A candidate
/// is listed when it is on screen, in the Dock or of a hidden app; Part 1
/// lists no window on another Space. At most `WireLimits.maxListWindows`
/// windows are listed: those on screen first, then those off screen, each
/// in catalog order.
public enum CatalogFilter {
    /// Smallest width and height, in points, of a listed window. Smaller
    /// windows are status items and helper windows, not documents.
    public static let minimumSide = 40.0

    // The layer of ordinary app windows.
    private static let normalLayer = 0

    /// The apps with listable windows in `catalog`, leaving out the app
    /// `ownBundleID`, sorted by name ignoring case (then process ID). Each
    /// app lists its windows on screen, then those off screen with their
    /// place, each in catalog order; a window without a title gets an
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
        let listed = catalog.compactMap { window in
            listedEntry(for: window, excluding: ownBundleID).map { (window: window, entry: $0) }
        }
        let onScreenFirst =
            listed.filter(\.window.isOnScreen) + listed.filter { !$0.window.isOnScreen }

        var groups: [Int32: AppGroup] = [:]
        for (window, entry) in onScreenFirst.prefix(WireLimits.maxListWindows) {
            groups[window.appPID, default: AppGroup(owner: window)].windows.append(entry)
        }

        let entries = groups.values.map { $0.entry(control: control($0.owner.bundleID)) }
        return fittedToControlMessage(entries.sorted(by: isOrderedBefore))
    }

    /// The window `id` in `catalog` if it passes the same rules as
    /// `apps(from:excludingBundleID:)`, its place's included; otherwise
    /// nil. It ignores the `WireLimits.maxListWindows` cap, so it also
    /// finds a window past it.
    public static func window(
        _ id: UInt32,
        in catalog: [CatalogWindow],
        excludingBundleID ownBundleID: String
    ) -> CatalogWindow? {
        catalog.first { window in
            window.id == id && listedEntry(for: window, excluding: ownBundleID) != nil
        }
    }

    // Whether `window` passes the per-window rules, wherever it is: an
    // ordinary window, not Sashwire's own, of a listable size and, off
    // screen, with a title that isn't blank. Listing also needs its place
    // to be listed (`isListedPlace(_:)`).
    static func isCandidate(_ window: CatalogWindow, excludingBundleID ownBundleID: String)
        -> Bool
    {
        guard isOrdinary(window, excludingBundleID: ownBundleID),
            listedSize(of: window.frame) != nil
        else {
            return false
        }

        return window.isOnScreen || !TerminalText.isBlank(window.title ?? "")
    }

    // The first window `id` in `catalog` that is a candidate
    // (`isCandidate(_:excludingBundleID:)`), wherever it is; otherwise nil.
    static func candidate(
        _ id: UInt32,
        in catalog: [CatalogWindow],
        excludingBundleID ownBundleID: String
    ) -> CatalogWindow? {
        catalog.first { window in
            window.id == id && isCandidate(window, excludingBundleID: ownBundleID)
        }
    }

    // Whether windows in `place` are listed: Part 1 lists none on another
    // Space.
    private static func isListedPlace(_ place: WindowPlace?) -> Bool {
        place != .otherSpace
    }

    // Whether `window` is an ordinary window (layer 0) of an app other
    // than Sashwire, whatever its title, size or place.
    static func isOrdinary(_ window: CatalogWindow, excludingBundleID ownBundleID: String)
        -> Bool
    {
        window.layer == normalLayer && window.bundleID != ownBundleID
    }

    // The entry `window` is listed with, place included, or nil when it
    // isn't listable.
    private static func listedEntry(
        for window: CatalogWindow,
        excluding ownBundleID: String
    ) -> WindowEntry? {
        guard isCandidate(window, excludingBundleID: ownBundleID), isListedPlace(window.place),
            let size = listedSize(of: window.frame)
        else {
            return nil
        }

        let title = WireLimits.clampedForWire(window.title ?? "")
        return WindowEntry(
            id: window.id, title: title, width: size.width, height: size.height,
            place: window.place)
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
