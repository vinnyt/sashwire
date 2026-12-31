import SashwireCore
import Testing

@testable import SashwireCLI

@Suite("CLI failure messages")
struct CLIFailureTests {
    @Test("each failure says what happened and what to do", arguments: messageSamples)
    func messages(failure: CLIFailure, message: String) {
        #expect(failure.message == message)
    }

    @Test("the not-running message gives the connector's wait")
    func notRunningGivesWait() {
        let seconds = Connector.launchWait.components.seconds

        #expect(CLIFailure.appNotRunning.message.contains("within \(seconds) seconds."))
    }

    @Test("the no-answer message gives the limit")
    func noAnswerGivesLimit() {
        let seconds = AnswerLimit.duration.components.seconds

        #expect(CLIFailure.noAnswer.message.contains("within \(seconds) seconds."))
    }

    @Test("a server's message is cut to 200 cells")
    func longServerMessage() {
        let reply = ErrorReply(code: .internal, message: String(repeating: "x", count: 300))

        #expect(CLIFailure.server(reply).message == String(repeating: "x", count: 199) + "…")
    }

    @Test("an app name in a message is cut to 200 cells")
    func longAppName() {
        let name = String(repeating: "x", count: 300)
        let fitted = String(repeating: "x", count: 199) + "…"

        #expect(
            CLIFailure.noSuchApp(name).message
                == "no app named '\(fitted)' has a window on screen. Run 'sashwire list'."
        )
    }
}

private let messageSamples: [(CLIFailure, String)] = [
    (.outputFailed, "couldn't write the output."),
    (
        .appNotRunning,
        "Sashwire.app isn't running and didn't start within 5 seconds. "
            + "Open it on the Mac, then try again."
    ),
    (
        .launchFailed,
        "couldn't start Sashwire.app. Is it installed? Open it on the Mac, then try again."
    ),
    (
        .untrustedServer,
        "the program listening on Sashwire's socket isn't Sashwire.app. "
            + "Quit it, then open Sashwire.app."
    ),
    (
        .versionMismatch(ours: 2, peer: 1),
        "Sashwire.app is older than this sashwire (protocol 1 vs 2). "
            + "Quit Sashwire.app and open it again."
    ),
    (
        .versionMismatch(ours: 1, peer: 2),
        "this sashwire is older than Sashwire.app (protocol 1 vs 2). "
            + "Use Sashwire.app/Contents/Helpers/sashwire or reinstall the command-line tool."
    ),
    (.server(ErrorReply(code: .notAllowed, message: "a\u{1B}[2Jb")), "a[2Jb"),
    (.serverClosed, "Sashwire.app closed the connection."),
    (
        .closedBeforeCheck,
        "the program on Sashwire's socket closed the connection "
            + "before it could be checked. If this keeps happening, update Sashwire.app."
    ),
    (.connectionLost, "lost the connection to Sashwire.app."),
    (
        .noAnswer,
        "Sashwire.app didn't answer within 30 seconds. "
            + "If it's stuck, quit it on the Mac and open it again."
    ),
    (.unexpectedReply, "Sashwire.app sent an unexpected reply."),
    (.noTerminal, "sashwire needs a terminal. Run it with ssh -t."),
    (.terminalTooSmall, "the terminal is too small. Make it at least 10 columns by 3 rows."),
    (
        .noKittyGraphics,
        "this terminal doesn't support the Kitty graphics protocol. "
            + "Use Ghostty, Kitty, WezTerm or iTerm2 3.7.9 or later."
    ),
    (.noCellSize, "couldn't read the terminal's cell size in pixels."),
    (.terminalLost, "lost the terminal."),
    (.noSuchWindow(99), "no window with id 99 is on screen. Run 'sashwire list'."),
    (
        .noSuchApp("No\u{1B}pe"),
        "no app named 'Nope' has a window on screen. Run 'sashwire list'."
    ),
    (
        .windowAway(7),
        "window 7 isn't on the Mac's screen. Run 'sashwire' and pick it to bring it there."
    ),
    (.noInstalledApp("xyz"), "no installed app matches 'xyz'."),
    (.noInstalledApp("x\u{1B}[2Jyz"), "no installed app matches 'x[2Jyz'."),
]
