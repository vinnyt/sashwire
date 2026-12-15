import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

@Suite("CLI runner: output and exit codes", .timeLimit(.minutes(1)))
struct CLIRunnerTests {
    private static let usageLine =
        "usage: sashwire [list | show <app name | window id> | launch <app name> | --version]\n"

    // Runs `arguments` with a transport that counts connection attempts
    // and never connects.
    private static func run(_ arguments: [String]) async -> (CLIOutcome, FakeTransport) {
        let transport = FakeTransport([])
        let environment = EnvironmentFixtures.environment(transport)
        return (await CLIRunner.run(arguments, environment: environment), transport)
    }

    @Test("--version prints the banner to stdout and never connects")
    func versionUnchanged() async {
        let (outcome, transport) = await Self.run(["--version"])

        #expect(outcome.exitCode == .success)
        #expect(outcome.standardOutput == "sashwire 1.1.1-dev (protocol 2)\n")
        #expect(outcome.standardError.isEmpty)
        #expect(transport.attempts == 0)
    }

    @Test("an unknown argument exits with EX_USAGE, names the argument and shows the usage")
    func unknownArgument() async {
        let (outcome, _) = await Self.run(["--bogus"])

        #expect(outcome.exitCode == .usage)
        #expect(outcome.exitCode.rawValue == 64)
        #expect(outcome.standardOutput.isEmpty)
        #expect(outcome.standardError == "sashwire: unknown argument '--bogus'\n" + Self.usageLine)
    }

    @Test(
        "an unknown argument is echoed inert and cut to 200 cells",
        arguments: [
            ("--bo\u{1B}[2Jgus", "--bo[2Jgus"),
            (String(repeating: "x", count: 300), String(repeating: "x", count: 199) + "…"),
        ]
    )
    func unknownArgumentFitted(argument: String, echoed: String) async {
        let (outcome, _) = await Self.run([argument])

        let expected = "sashwire: unknown argument '\(echoed)'\n" + Self.usageLine
        #expect(outcome.standardError == expected)
    }

    @Test("show without a target exits with EX_USAGE and shows the usage")
    func showWithoutTargetIsUsage() async {
        let (outcome, _) = await Self.run(["show"])

        #expect(outcome.exitCode == .usage)
        #expect(outcome.standardOutput.isEmpty)
        #expect(
            outcome.standardError
                == "sashwire: show needs an app name or a window id\n" + Self.usageLine
        )
    }

    @Test("launch without a name exits with EX_USAGE and shows the usage")
    func launchWithoutNameIsUsage() async {
        let (outcome, _) = await Self.run(["launch"])

        #expect(outcome.exitCode == .usage)
        #expect(outcome.standardOutput.isEmpty)
        #expect(outcome.standardError == "sashwire: launch needs an app name\n" + Self.usageLine)
    }

    @Test(
        "usage errors never connect",
        arguments: [["--bogus"], ["show"], ["launch"], ["list", "extra"], ["--version", "extra"]]
    )
    func usageErrorsNeverConnect(arguments: [String]) async {
        let (outcome, transport) = await Self.run(arguments)

        #expect(outcome.exitCode == .usage)
        #expect(transport.attempts == 0)
    }

    @Test("list prints the app's windows")
    func listPrintsWindows() async {
        let link = FakeLink([
            .message(.hello(.current)), .message(.listReply(1, [AppFixtures.safari])),
        ])
        let environment = EnvironmentFixtures.environment(
            EnvironmentFixtures.connecting(to: link)
        )

        let outcome = await CLIRunner.run(["list"], environment: environment)

        #expect(outcome.exitCode == .success)
        #expect(outcome.standardOutput == "42\tSafari\tGitHub\n")
        #expect(outcome.standardError.isEmpty)
    }

    @Test("launch starts the named app")
    func launchStartsApp() async {
        let notes = AppFixtures.installed("Notes", "Notes.app")
        let link = FakeLink([
            .message(.hello(.current)), .message(.appsReply(1, [notes])),
            .message(.launchReply(2, AppFixtures.notes(7, "Groceries"))),
        ])
        let environment = EnvironmentFixtures.environment(
            EnvironmentFixtures.connecting(to: link)
        )

        let outcome = await CLIRunner.run(["launch", "Notes"], environment: environment)

        #expect(outcome.standardOutput == LaunchFlow.started("Notes", windows: 1) + "\n")
        #expect(link.sent.last == .launch(2, notes.target))
    }

    // SIGINT ends the process unless the CLI watches it, which only a
    // session does, once it has the terminal. So while a command waits for
    // the app, Ctrl-C ends it as ever; otherwise the limit ends the wait.
    @Test(
        "every command gives up on an app that sends no hello, watching no signals meanwhile",
        arguments: [["list"], ["launch", "Notes"], ["show", "Safari"], []]
    )
    func noHelloInTime(arguments: [String]) async {
        let link = FakeLink([], then: .staysOpen)
        let answerTimer = FakeSleeper(.immediate)
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let environment = EnvironmentFixtures.environment(
            EnvironmentFixtures.connecting(to: link), answerTimer: answerTimer,
            terminal: terminal)

        let outcome = await CLIRunner.run(arguments, environment: environment)

        #expect(outcome == CLIRunner.outcome(for: .noAnswer))
        #expect(outcome.exitCode.rawValue == 1)
        #expect(answerTimer.recorded == [AnswerLimit.duration])
        #expect(terminal.calls.isEmpty)
        #expect(link.attempted.isEmpty)
        #expect(link.closeCount == 1)
    }

    @Test("a failure prints its message after the tool's name and exits with failure")
    func failureOutcome() {
        let outcome = CLIRunner.outcome(for: .serverClosed)

        #expect(outcome.exitCode == .failure)
        #expect(outcome.standardOutput.isEmpty)
        #expect(outcome.standardError == "sashwire: Sashwire.app closed the connection.\n")
    }
}
