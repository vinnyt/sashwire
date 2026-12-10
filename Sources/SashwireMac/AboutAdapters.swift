import AppKit
import SashwireAppCore

/// Reads Sashwire.app's version and the files in its
/// `Contents/Resources`, from the main bundle.
public struct MainBundleReader: VersionReading, ResourceReading {
    private static let shortVersionKey = "CFBundleShortVersionString"

    /// A reader of the main bundle, read on each call.
    public init() {}

    /// The bundle's short version; nil outside a bundle.
    public func shortVersion() -> String? {
        Bundle.main.object(forInfoDictionaryKey: Self.shortVersionKey) as? String
    }

    /// The UTF-8 text of `name` in `Contents/Resources`; nil when it is
    /// missing or isn't UTF-8 text.
    public func text(named name: String) -> String? {
        guard let url = Bundle.main.url(forResource: name, withExtension: nil) else {
            return nil
        }

        return try? String(contentsOf: url, encoding: .utf8)
    }
}

/// Keeps the last version About was opened in, in Sashwire.app's
/// defaults (`org.vinnyt.sashwire`), under
/// `AboutDefaults.lastSeenVersionKey`.
public struct DefaultsAboutMemory: AboutMemory {
    /// A memory that reads and writes the standard defaults each time.
    public init() {}

    /// The version stored; nil when there is none.
    public func lastSeenVersion() -> String? {
        UserDefaults.standard.string(forKey: AboutDefaults.lastSeenVersionKey)
    }

    /// Stores `version`.
    public func remember(_ version: String) {
        UserDefaults.standard.set(version, forKey: AboutDefaults.lastSeenVersionKey)
    }
}

/// Opens web addresses in the default browser, through `NSWorkspace`.
public struct WorkspaceLinkOpener: LinkOpening {
    /// An opener that asks `NSWorkspace` each time.
    public init() {}

    /// Opens `address`. About's addresses are fixed and always parse.
    public func open(_ address: String) {
        guard let url = URL(string: address) else {
            return
        }

        NSWorkspace.shared.open(url)
    }
}
