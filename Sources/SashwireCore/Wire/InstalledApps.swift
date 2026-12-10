// Payloads of the installed-app and launch messages. Names, identifiers
// and file names come from app bundles, which anyone can write: they are
// bounded here and must go through `TerminalText.fitted(_:toCells:)`
// before display.

/// One of the five folders Sashwire lists installed apps from.
///
/// It crosses the wire as its label, never as a path, so the Mac user's
/// home folder never leaves the Mac. Raw values are part of the protocol:
/// never rename a case.
public enum AppFolder: String, Codable, CaseIterable, Sendable {
    /// `/Applications`.
    case applications

    /// `/Applications/Utilities`.
    case utilities

    /// `/System/Applications`.
    case system

    /// `/System/Applications/Utilities`.
    case systemUtilities

    /// `~/Applications`, in the Mac user's home folder.
    case home

    /// The folder as people see it, such as `/Applications`. For display
    /// only: `home` is shown as `~/Applications`, not resolved.
    public var displayPath: String {
        switch self {
        case .applications: "/Applications"
        case .utilities: "/Applications/Utilities"
        case .system: "/System/Applications"
        case .systemUtilities: "/System/Applications/Utilities"
        case .home: "~/Applications"
        }
    }
}

/// An app bundle in one of the `AppFolder`s, as listed in an `appsReply`.
public struct InstalledApp: Codable, Equatable, Sendable {
    /// The app's bundle identifier, such as `com.apple.Notes`.
    public let bundleID: String

    /// The app's name for people.
    public let name: String

    /// The folder holding the bundle.
    public let folder: AppFolder

    /// The bundle's file name, such as `Xcode-beta.app`. It tells apart two
    /// copies of an app with the same bundle identifier.
    public let fileName: String

    /// The app whose bundle `fileName` is in `folder`.
    public init(bundleID: String, name: String, folder: AppFolder, fileName: String) {
        self.bundleID = bundleID
        self.name = name
        self.folder = folder
        self.fileName = fileName
    }

    /// What `launch` sends to start this copy of the app.
    public var target: LaunchTarget {
        LaunchTarget(bundleID: bundleID, folder: folder, fileName: fileName)
    }

    // Throws `.malformed(.appsReply)` when a string is over its limit.
    func validate() throws(WireError) {
        try WireLimits.checkLength(bundleID, .appsReply)
        try WireLimits.checkLength(name, .appsReply)
        try WireLimits.checkLength(fileName, .appsReply)
    }
}

/// The installed app a `launch` asks to start: one bundle, named by its
/// folder and file name, and the identifier that bundle must have.
public struct LaunchTarget: Codable, Hashable, Sendable {
    /// The bundle identifier the bundle must have.
    public let bundleID: String

    /// The folder holding the bundle.
    public let folder: AppFolder

    /// The bundle's file name, such as `Notes.app`.
    public let fileName: String

    /// The bundle `fileName` in `folder`, whose identifier is `bundleID`.
    public init(bundleID: String, folder: AppFolder, fileName: String) {
        self.bundleID = bundleID
        self.folder = folder
        self.fileName = fileName
    }
}

// MARK: - Bodies

// The body of `appsReply`.
struct AppsList: JSONPayload {
    let apps: [InstalledApp]

    func validate() throws(WireError) {
        guard apps.count <= WireLimits.maxInstalledApps else {
            throw .malformed(.appsReply)
        }

        for app in apps {
            try app.validate()
        }
    }
}

// The body of `launch`.
extension LaunchTarget: JSONPayload {
    func validate() throws(WireError) {
        try WireLimits.checkLength(bundleID, .launch)
        try WireLimits.checkLength(fileName, .launch)
    }
}

// The body of `launchReply`: the started app, sent only once it has a
// window that can be shown.
extension AppEntry: JSONPayload {
    func validate() throws(WireError) {
        guard (1...WireLimits.maxListWindows).contains(windows.count) else {
            throw .malformed(.launchReply)
        }

        try validate(in: .launchReply)
    }
}
