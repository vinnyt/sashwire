import SashwireCore

/// Which installed apps Sashwire.app lists, and so can launch.
///
/// A bundle is listed when it has a bundle identifier that isn't empty or
/// Sashwire's own, and its identifier and file name each fit
/// `WireLimits.maxStringBytes` whole: cut, they would no longer name the
/// bundle. Two copies of one app are both listed; their folder and file
/// name tell them apart.
public enum InstalledAppList {
    // The file name extension of app bundles.
    private static let appSuffix = ".app"

    /// The apps listed from `scan`, leaving out the app `ownBundleID`,
    /// sorted by name ignoring case, then folder order (as `AppFolder`
    /// declares it), then file name. At most `WireLimits.maxInstalledApps`
    /// are listed, and fewer when `.appsReply` of them, naming the largest
    /// request id, wouldn't fit `WireLimits.maxControlBytes`, as the real
    /// encoder measures it: apps are dropped from the end of the sorted
    /// list.
    public static func apps(
        from scan: [ScannedBundle],
        excludingBundleID ownBundleID: String
    ) -> [InstalledApp] {
        let listed = scan.compactMap { bundle in
            listedApp(for: bundle, excluding: ownBundleID).map { (key: SortKey($0), app: $0) }
        }
        let sorted = listed.sorted { $0.key < $1.key }.map(\.app)
        return fittedToControlMessage(Array(sorted.prefix(WireLimits.maxInstalledApps)))
    }

    /// The bundle in `scan` that `target` names: the same folder and file
    /// name, with the identifier `target.bundleID`, and listable by the
    /// same rules as `apps(from:excludingBundleID:)`; otherwise nil. It
    /// ignores the `WireLimits.maxInstalledApps` cap and the reply's fit,
    /// so it also finds a bundle they cut from the list.
    public static func bundle(
        for target: LaunchTarget,
        in scan: [ScannedBundle],
        excludingBundleID ownBundleID: String
    ) -> ScannedBundle? {
        scan.first { bundle in
            bundle.folder == target.folder && bundle.fileName == target.fileName
                && bundle.bundleID == target.bundleID
                && listedApp(for: bundle, excluding: ownBundleID) != nil
        }
    }

    /// The app's name for people: its display name, else its bundle name,
    /// else its file name without `.app`, cut to `WireLimits.maxStringBytes`
    /// by `WireLimits.clampedForWire(_:)`. A name that is blank
    /// (`TerminalText.isBlank(_:)`) is passed over.
    public static func name(of bundle: ScannedBundle) -> String {
        let names = [bundle.displayName, bundle.bundleName].compactMap { name in
            name.map(WireLimits.clampedForWire)
        }
        if let name = names.first(where: { !TerminalText.isBlank($0) }) {
            return name
        }

        var stem = bundle.fileName
        if stem.hasSuffix(appSuffix) {
            stem.removeLast(appSuffix.count)
        }
        return WireLimits.clampedForWire(stem)
    }

    // The app `bundle` is listed as, or nil when it isn't listable. An
    // empty identifier counts as none: windows of processes without a
    // bundle have an empty one, which a launch must never match.
    private static func listedApp(
        for bundle: ScannedBundle,
        excluding ownBundleID: String
    ) -> InstalledApp? {
        guard let bundleID = bundle.bundleID, !bundleID.isEmpty, bundleID != ownBundleID,
            fitsWire(bundleID), fitsWire(bundle.fileName)
        else {
            return nil
        }

        return InstalledApp(
            bundleID: bundleID, name: name(of: bundle), folder: bundle.folder,
            fileName: bundle.fileName)
    }

    // Whether `text` fits a wire string whole.
    private static func fitsWire(_ text: String) -> Bool {
        text.utf8.count <= WireLimits.maxStringBytes
    }

    // The longest prefix of `apps` whose `.appsReply` encodes, found by a
    // binary search on its length. The empty prefix always encodes.
    private static func fittedToControlMessage(_ apps: [InstalledApp]) -> [InstalledApp] {
        guard !encodes(apps[...]) else {
            return apps
        }

        // A prefix of `fits` apps encodes; one of `tooMany` doesn't.
        var fits = 0
        var tooMany = apps.count
        while tooMany - fits > 1 {
            let middle = fits + (tooMany - fits) / 2
            if encodes(apps.prefix(middle)) {
                fits = middle
            } else {
                tooMany = middle
            }
        }
        return Array(apps.prefix(fits))
    }

    // Whether the real encoder accepts `.appsReply` of `apps` answering
    // the largest id, the longest one, so the list fits any reply.
    private static func encodes(_ apps: ArraySlice<InstalledApp>) -> Bool {
        (try? WireEncoder.encode(.appsReply(.largest, Array(apps)))) != nil
    }
}

// Where an app comes in the list: by name ignoring case, then folder
// order, then file name. Names are lowercased once, not per comparison.
private struct SortKey: Comparable {
    let name: String
    let folder: Int
    let fileName: String

    init(_ app: InstalledApp) {
        name = app.name.lowercased()
        // Every folder is in `allCases`; the fallback never happens.
        folder = AppFolder.allCases.firstIndex(of: app.folder) ?? AppFolder.allCases.count
        fileName = app.fileName
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.name, lhs.folder, lhs.fileName) < (rhs.name, rhs.folder, rhs.fileName)
    }
}
