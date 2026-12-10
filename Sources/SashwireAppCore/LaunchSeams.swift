import Foundation
import SashwireCore

// The protocols listing and launching installed apps use to reach macOS,
// and the values they carry. SashwireMac adapts them to the system; tests
// use the fakes in SashwireTestSupport.

/// An `.app` bundle directly inside one of the `AppFolder`s, as the
/// scanner read it. The strings come from the bundle's `Info.plist`, which
/// anyone can write.
public struct ScannedBundle: Equatable, Sendable {
    /// The folder holding the bundle.
    public let folder: AppFolder

    /// The bundle's file name, such as `Notes.app`.
    public let fileName: String

    /// Where the bundle is. It stays on the Mac: the wire carries `folder`
    /// and `fileName` instead.
    public let url: URL

    /// The bundle's identifier (`CFBundleIdentifier`), or nil when it has
    /// none.
    public let bundleID: String?

    /// The bundle's `CFBundleDisplayName`, or nil when it has none.
    public let displayName: String?

    /// The bundle's `CFBundleName`, or nil when it has none.
    public let bundleName: String?

    /// The bundle `fileName` in `folder`, found at `url`, as read.
    public init(
        folder: AppFolder,
        fileName: String,
        url: URL,
        bundleID: String?,
        displayName: String?,
        bundleName: String?
    ) {
        self.folder = folder
        self.fileName = fileName
        self.url = url
        self.bundleID = bundleID
        self.displayName = displayName
        self.bundleName = bundleName
    }
}

/// Finds the installed apps' bundles.
public protocol InstalledAppScanning: Sendable {
    /// The `.app` bundles directly inside the five `AppFolder`s, read
    /// fresh on each call. A folder that is missing or can't be read gives
    /// none.
    func bundles() async -> [ScannedBundle]
}

/// An app couldn't be started. It carries no detail, which could name the
/// app or its path.
public struct LaunchFailure: Error, Equatable {
    /// The failure.
    public init() {}
}

/// Starts apps.
public protocol AppLaunching: Sendable {
    /// Opens the app bundle at `url` and activates it, as a person
    /// launching it would; its process ID. An app that runs already is
    /// activated. Throws when the app can't be started. It may wait for a
    /// person at the Mac, as at a first launch's prompt, and need not watch
    /// for cancellation: callers bound the wait.
    func open(_ url: URL) async throws(LaunchFailure) -> Int32
}

/// What a session uses to list and launch installed apps.
public struct LaunchDependencies: Sendable {
    /// Finds the installed apps.
    public let scanner: any InstalledAppScanning

    /// Starts them.
    public let launcher: any AppLaunching

    /// Dependencies for listing and launching.
    public init(scanner: any InstalledAppScanning, launcher: any AppLaunching) {
        self.scanner = scanner
        self.launcher = launcher
    }
}
