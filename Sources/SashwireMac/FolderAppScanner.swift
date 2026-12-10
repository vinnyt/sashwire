import Dispatch
import Foundation
import SashwireAppCore
import SashwireCore

/// Finds the installed apps' bundles with `FileManager`. Each bundle's
/// identifier comes from its `Info.plist` read uncached with
/// `CFBundleCopyInfoDictionaryInDirectory`, so a launch checks the bundle
/// now on disk. Its names are localized through `Bundle(url:)`, which
/// Foundation caches by path for the life of the process, falling back to
/// the uncached raw values. Names are display-only: at worst a renamed app
/// keeps its old name until Sashwire.app restarts, and a bundle first seen
/// mid-install still gets fresh raw names.
public struct FolderAppScanner: InstalledAppScanning {
    // The serial queue the blocking folder and `Info.plist` reads run on,
    // which would otherwise hold a thread of Swift's cooperative pool.
    private static let queue = DispatchQueue(label: "org.vinnyt.sashwire.app-scan")

    // The file name extension of app bundles.
    private static let appExtension = "app"

    // The `Info.plist` keys of an app's identifier and names.
    private static let bundleIDKey = "CFBundleIdentifier"
    private static let displayNameKey = "CFBundleDisplayName"
    private static let bundleNameKey = "CFBundleName"

    /// A scanner that reads the folders on each call.
    public init() {}

    /// The `.app` bundles directly inside each `AppFolder`, read on the
    /// scanner's own serial queue. Identifiers are read from disk on every
    /// call, uncached. Names are localized through `Bundle`, which
    /// Foundation caches by path for the life of the process, else the
    /// uncached raw `Info.plist` values. A missing or unreadable folder
    /// gives none.
    public func bundles() async -> [ScannedBundle] {
        await withCheckedContinuation { continuation in
            Self.queue.async {
                continuation.resume(returning: AppFolder.allCases.flatMap(Self.bundles(in:)))
            }
        }
    }

    // The `.app` bundles directly inside `folder`, hidden files left out.
    private static func bundles(in folder: AppFolder) -> [ScannedBundle] {
        guard
            let entries = try? FileManager.default.contentsOfDirectory(
                at: url(of: folder), includingPropertiesForKeys: nil,
                options: .skipsHiddenFiles)
        else {
            return []
        }

        return entries.filter { $0.pathExtension == appExtension }.map { url in
            // The raw `Info.plist`, read from disk on every call; empty when
            // it is missing or malformed.
            let info = CFBundleCopyInfoDictionaryInDirectory(url as CFURL) as? [String: Any]

            // Localized names, cached by path (see the type).
            let bundle = Bundle(url: url)
            return ScannedBundle(
                folder: folder,
                fileName: url.lastPathComponent,
                url: url,
                bundleID: info?[bundleIDKey] as? String,
                displayName: name(displayNameKey, in: bundle, raw: info),
                bundleName: name(bundleNameKey, in: bundle, raw: info)
            )
        }
    }

    // The name under `key`: localized through `bundle` when it has one,
    // else the raw value in `info`.
    private static func name(_ key: String, in bundle: Bundle?, raw info: [String: Any]?)
        -> String?
    {
        (bundle?.object(forInfoDictionaryKey: key) as? String) ?? (info?[key] as? String)
    }

    // Where `folder` is on this Mac. Only here does a label become a path.
    private static func url(of folder: AppFolder) -> URL {
        switch folder {
        case .applications:
            URL(filePath: "/Applications", directoryHint: .isDirectory)
        case .utilities:
            URL(filePath: "/Applications/Utilities", directoryHint: .isDirectory)
        case .system:
            URL(filePath: "/System/Applications", directoryHint: .isDirectory)
        case .systemUtilities:
            URL(filePath: "/System/Applications/Utilities", directoryHint: .isDirectory)
        case .home:
            FileManager.default.homeDirectoryForCurrentUser.appending(
                path: "Applications", directoryHint: .isDirectory)
        }
    }
}
