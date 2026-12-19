import SashwireCore

/// Why a `sashwire` command failed. Printed as `sashwire: <message>`, and
/// the command exits with `ExitCode.failure`.
public enum CLIFailure: Error, Equatable, Sendable {
    /// Sashwire.app wasn't running and didn't start in time.
    case appNotRunning

    /// Sashwire.app couldn't be started.
    case launchFailed

    /// The program holding Sashwire's socket failed the CLI's checks.
    case untrustedServer

    /// The CLI and Sashwire.app speak different protocol versions.
    case versionMismatch(ours: UInt16, peer: UInt16)

    /// Sashwire.app refused the request or failed.
    case server(ErrorReply)

    /// Sashwire.app closed the connection.
    case serverClosed

    /// The server's end of the connection couldn't be read once its hello
    /// was in: the app closed it (a release that refuses this sashwire
    /// does so every time), or whatever wrote the hello has exited.
    case closedBeforeCheck

    /// Reading from or writing to Sashwire.app failed.
    case connectionLost

    /// Sashwire.app answered with a message the CLI didn't expect.
    case unexpectedReply

    /// Sashwire.app didn't answer within `AnswerLimit.duration`.
    case noAnswer

    /// Standard input or output isn't a terminal.
    case noTerminal

    /// The terminal is smaller than `PaneLimits` allows.
    case terminalTooSmall

    /// The terminal didn't answer the Kitty graphics query.
    case noKittyGraphics

    /// The terminal didn't report its cell size in pixels.
    case noCellSize

    /// Writing to the terminal failed.
    case terminalLost

    /// The command's output couldn't be written in full.
    case outputFailed

    /// No window on screen has this id.
    case noSuchWindow(UInt32)

    /// The window exists but isn't on the Mac's screen.
    case windowAway(UInt32)

    /// No app with this name has a window on screen.
    case noSuchApp(String)

    /// No installed app matches what `sashwire launch` was given.
    case noInstalledApp(String)

    /// Most cells that untrusted text (a server's message, a typed app
    /// name) takes in a message.
    private static let textCells = 200

    private static let listHint = "Run 'sashwire list'."

    // Whole seconds the connector waits for the app to start.
    private static let launchSeconds = Connector.launchWait.components.seconds

    // Whole seconds the CLI waits for each of the app's answers.
    private static let answerSeconds = AnswerLimit.duration.components.seconds

    /// What went wrong and what to do about it, for people. Untrusted text
    /// in it has been through `TerminalText.fitted(_:toCells:)`.
    public var message: String {
        switch self {
        case .appNotRunning:
            return
                "Sashwire.app isn't running and didn't start within \(Self.launchSeconds) seconds. "
                + "Open it on the Mac, then try again."

        case .launchFailed:
            return "couldn't start Sashwire.app. Is it installed? "
                + "Open it on the Mac, then try again."

        case .untrustedServer:
            return "the program listening on Sashwire's socket isn't Sashwire.app. "
                + "Quit it, then open Sashwire.app."

        case .versionMismatch(let ours, let peer):
            return Self.versionMessage(ours: ours, peer: peer)

        case .server(let reply):
            return TerminalText.fitted(reply.message, toCells: Self.textCells)

        case .serverClosed:
            return "Sashwire.app closed the connection."

        case .closedBeforeCheck:
            return "the program on Sashwire's socket closed the connection "
                + "before it could be checked. If this keeps happening, update Sashwire.app."

        case .connectionLost:
            return "lost the connection to Sashwire.app."

        case .unexpectedReply:
            return "Sashwire.app sent an unexpected reply."

        case .noAnswer:
            return "Sashwire.app didn't answer within \(Self.answerSeconds) seconds. "
                + "If it's stuck, quit it on the Mac and open it again."

        case .noTerminal:
            return "sashwire needs a terminal. Run it with ssh -t."

        case .terminalTooSmall:
            return "the terminal is too small. Make it at least "
                + "\(PaneLimits.minColumns) columns by \(PaneLimits.minRows) rows."

        case .noKittyGraphics:
            return "this terminal doesn't support the Kitty graphics protocol. "
                + "Use Ghostty, Kitty, WezTerm or iTerm2 3.7.9 or later."

        case .noCellSize:
            return "couldn't read the terminal's cell size in pixels."

        case .terminalLost:
            return "lost the terminal."

        case .outputFailed:
            return "couldn't write the output."

        case .noSuchWindow(let windowID):
            return "no window with id \(windowID) is on screen. \(Self.listHint)"

        case .windowAway(let windowID):
            return "window \(windowID) isn't on the Mac's screen. "
                + "Run 'sashwire' and pick it to bring it there."

        case .noSuchApp(let name):
            let fittedName = TerminalText.fitted(name, toCells: Self.textCells)
            return "no app named '\(fittedName)' has a window on screen. \(Self.listHint)"

        case .noInstalledApp(let query):
            let fittedQuery = TerminalText.fitted(query, toCells: Self.textCells)
            return "no installed app matches '\(fittedQuery)'."
        }
    }

    // The older side is the one to replace.
    private static func versionMessage(ours: UInt16, peer: UInt16) -> String {
        if peer < ours {
            return "Sashwire.app is older than this sashwire (protocol \(peer) vs \(ours)). "
                + "Quit Sashwire.app and open it again."
        }

        return "this sashwire is older than Sashwire.app (protocol \(ours) vs \(peer)). "
            + "Use Sashwire.app/Contents/Helpers/sashwire or reinstall the command-line tool."
    }
}
