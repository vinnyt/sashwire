import SashwireCore

/// Facts about this Mac and this copy of Sashwire.app that setup shows or
/// relaunches with.
public struct HostFacts: Equatable, Sendable {
    /// The short name of the user running Sashwire.app, such as `v`.
    public let userName: String

    /// The Mac's local host name without `.local`, such as `Vs-Mac`, if
    /// known.
    public let localHostName: String?

    /// The user's home folder, such as `/Users/v`.
    public let homeDirectory: String

    /// Sashwire.app's path, such as `/Users/v/Applications/Sashwire.app`.
    public let bundlePath: String

    /// This copy's process ID.
    public let processID: Int32

    /// The form this macOS gives the permission to control apps.
    public let controlPermission: ControlPermission

    /// Facts as read from macOS.
    public init(
        userName: String,
        localHostName: String?,
        homeDirectory: String,
        bundlePath: String,
        processID: Int32,
        controlPermission: ControlPermission
    ) {
        self.userName = userName
        self.localHostName = localHostName
        self.homeDirectory = homeDirectory
        self.bundlePath = bundlePath
        self.processID = processID
        self.controlPermission = controlPermission
    }
}

// Whether Screen Recording works in this copy of Sashwire.app.
enum ScreenRecordingState: Equatable, Sendable {
    // Not granted.
    case missing

    // Granted while this copy runs; it takes effect after a reopen.
    case needsReopen

    // Granted and in effect.
    case ready
}

// Whether something on this Mac accepts SSH connections.
enum RemoteLoginState: Equatable, Sendable {
    // Not checked yet; the step doesn't tick off.
    case unknown

    // Nothing accepted a connection.
    case off

    // Something accepts SSH connections: a connection was accepted.
    case accepting
}

// Whether `sashwire` runs by name: the menu item's Install Command-Line
// Tool… would find it there already.
enum ToolStepState: Equatable, Sendable {
    // /usr/local/bin/sashwire links to this copy, or Homebrew's link is
    // there.
    case installed

    // Anything else: nothing, a link to another copy, or a file Sashwire
    // didn't make.
    case notInstalled

    // This copy can't install it, for the reason given.
    case unavailable(ToolInstallProblem)
}

// Everything the step list depends on.
struct SetupFacts: Equatable, Sendable {
    let screenRecording: ScreenRecordingState
    // Which apps Sashwire may control.
    let reach: ControlReach

    let input: InputSupport

    // Steps the person put off with "Not now" or "Skip".
    let deferred: Set<DeferrableStep>

    let remoteLogin: RemoteLoginState
    let commandLineTool: ToolStepState

    // Permissions whose System Settings page was opened in this run.
    let settingsOpened: Set<PermissionKind>

    let notice: GrantNotice

    let host: HostFacts
}
