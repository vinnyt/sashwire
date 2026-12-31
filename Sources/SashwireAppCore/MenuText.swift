import SashwireCore

/// The text of Sashwire.app's menu bar item.
///
/// App names, window titles and SSH client labels come from other apps
/// or the CLI, so each goes through `TerminalText.fitted(_:toCells:)`. A
/// blank title (`TerminalText.isBlank(_:)`) shows as
/// `TerminalText.untitled`, as in `sashwire list`.
public enum MenuText {
    /// Shown when another program holds Sashwire's socket, so the app
    /// refuses to serve.
    public static let socketHeldLine = "Another program holds Sashwire's socket"

    /// Shown when the app couldn't set up its socket.
    public static let socketFailedLine = "Sashwire couldn't open its socket"

    /// The item that opens the setup window, above Quit.
    public static let setUpTitle = "Set Up Sashwire…"

    // Most cells each part of a share line takes.
    private static let appCells = 30
    private static let titleCells = 40
    private static let clientCells = 45

    private static let notSharingLine = "Not sharing"
    private static let titleSeparator = " — "
    private static let quote = "\""
    private static let clientPrefix = "   ssh "
    private static let unknownClient = "unknown"

    // Only a client read from the session's connection is marked as
    // coming via this Mac; one the CLI reported is marked as unverified,
    // whatever it says. Any SSH user can come via this Mac (`ssh -J`
    // through it, or a forward to its port 22), so the mark names the
    // route, never who is at the Mac.
    private static let viaThisMacMark = " (via this Mac)"
    private static let unverifiedMark = " (unverified)"

    // The permissions line, with two spaces between marks, as in the
    // parent design's drawing.
    private static let permissionsPrefix = "Permissions: "
    private static let screenName = "Screen"
    private static let inputName = "Input"
    private static let nameSeparator = " "
    private static let markSeparator = "  "
    private static let grantedMark = "✓"
    private static let deniedMark = "✗"
    private static let chosenAppsMark = " (chosen apps)"

    // SF Symbols: hollow when idle, filled while sharing.
    private static let idleSymbol = "circle"
    private static let sharingSymbol = "circle.inset.filled"

    /// The lines at the top of the menu: how many windows are shared, such
    /// as `["Sharing 2 windows"]` or `["Not sharing"]`.
    public static func statusLines(shareCount: Int) -> [String] {
        [sharingLine(shareCount)]
    }

    /// The permissions line: a mark for Screen Recording, then one for
    /// Accessibility (as "Input") only once Sashwire has input, which says
    /// so when it is for chosen apps. It opens setup when a mark it shows
    /// is ✗, and only informs otherwise.
    ///
    ///     Permissions: Screen ✓           (inform)
    ///     Permissions: Screen ✓  Input ✗  (opensSetup)
    public static func permissionsLine(
        screenRecording: Permission,
        control: ControlReach,
        input: InputSupport
    ) -> MenuLine {
        var marks = [screenName + nameSeparator + mark(screenRecording)]
        var needsSetup = screenRecording == .denied
        if input == .available {
            let limit = control == .chosenApps ? chosenAppsMark : ""
            marks.append(inputName + nameSeparator + mark(control.permission) + limit)
            needsSetup = needsSetup || control == .noApps
        }

        return MenuLine(
            title: permissionsPrefix + marks.joined(separator: markSeparator),
            role: needsSetup ? .opensSetup : .inform)
    }

    /// The line for one share: app name (30 cells), quoted title (40
    /// cells) and SSH client (45 cells, then its mark), such as
    /// `Safari — "GitHub"   ssh 10.0.0.12`. A window brought here from
    /// elsewhere says so after its title: `Notes — "Groceries" from the
    /// Dock   ssh 10.0.0.12`. A verified client on this Mac
    /// is marked `(via this Mac)`. A reported one is marked `(unverified)`,
    /// or shows as `unknown` when missing or blank.
    public static func shareLine(_ share: Share) -> String {
        let app = TerminalText.fitted(share.appName, toCells: appCells)
        let title = quote + shownTitle(share.windowTitle) + quote
        return app + titleSeparator + title + originNote(share.origin) + clientPrefix
            + shownClient(share.sshClient)
    }

    /// The SF Symbol for the menu bar item: `circle` when idle,
    /// `circle.inset.filled` while sharing.
    public static func symbolName(shareCount: Int) -> String {
        shareCount > 0 ? sharingSymbol : idleSymbol
    }

    // Our own copy, so it isn't fitted: only the title is another app's.
    private static func originNote(_ origin: WindowPlace?) -> String {
        switch origin {
        case nil:
            ""
        case .dock:
            " from the Dock"
        case .hiddenApp:
            " from a hidden app"
        case .otherSpace:
            " from another Space"
        }
    }

    private static func sharingLine(_ shareCount: Int) -> String {
        switch shareCount {
        case ...0:
            notSharingLine
        case 1:
            "Sharing 1 window"
        default:
            "Sharing \(shareCount) windows"
        }
    }

    private static func mark(_ permission: Permission) -> String {
        switch permission {
        case .granted:
            grantedMark
        case .denied:
            deniedMark
        }
    }

    private static func shownTitle(_ untrusted: String) -> String {
        if TerminalText.isBlank(untrusted) {
            return TerminalText.untitled
        }

        return TerminalText.fitted(untrusted, toCells: titleCells)
    }

    private static func shownClient(_ client: ShareClient) -> String {
        switch client {
        case .verified(let session):
            let shown = TerminalText.fitted(session.address.description, toCells: clientCells)
            return session.isViaThisMac ? shown + viaThisMacMark : shown
        case .reported(let label):
            guard let label, !TerminalText.isBlank(label) else {
                return unknownClient
            }

            return TerminalText.fitted(label, toCells: clientCells) + unverifiedMark
        }
    }
}

/// A menu line, and what choosing it does.
public struct MenuLine: Equatable, Sendable {
    /// The line's text.
    public let title: String

    /// What choosing it does.
    public let role: MenuLineRole

    /// A line showing `title` that does what `role` says.
    public init(title: String, role: MenuLineRole) {
        self.title = title
        self.role = role
    }
}

/// What choosing a menu line does.
public enum MenuLineRole: Equatable, Sendable {
    /// Nothing: the line is disabled and only informs.
    case inform

    /// Opens the setup window.
    case opensSetup
}
