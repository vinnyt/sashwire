import Foundation
import SashwireTestSupport
import Testing

@testable import SashwireCLI
@testable import SashwireCore

@Suite("Launch flow", .timeLimit(.minutes(1)))
struct LaunchFlowTests {
    private static let notes = AppFixtures.installed("Notes", "Notes.app")
    private static let xcode = AppFixtures.installed("Xcode", "Xcode.app")
    private static let homeXcode = AppFixtures.installed("Xcode", "Xcode.app", in: .home)

    // Notes running with two windows, as the app answers a launch.
    private static let notesRunning = AppFixtures.app(
        "Notes",
        windows: [AppFixtures.window(7, "Groceries"), AppFixtures.window(8, "Ideas")]
    )

    // `sashwire launch query` against an app that does `script`, then hangs
    // up.
    private static func launch(
        _ query: String,
        _ script: [FakeLink.Incoming]
    ) async -> (outcome: CLIOutcome, link: FakeLink) {
        let link = FakeLink(script)
        let transport = EnvironmentFixtures.connecting(to: link)
        let flow = LaunchFlow(environment: EnvironmentFixtures.environment(transport))
        return (await flow.run(query), link)
    }

    // The app's side up to its list of installed `apps`.
    private static func listing(_ apps: [InstalledApp]) -> [FakeLink.Incoming] {
        [.message(.hello(.current)), .message(.appsReply(1, apps))]
    }

    // `count` installed apps, "App 01" to "App nn", in /Applications.
    private static func numberedApps(_ count: Int) -> [InstalledApp] {
        (1...count).map { number in
            AppFixtures.installed(appName(number), appName(number) + ".app")
        }
    }

    // "App 01" for 1.
    private static func appName(_ number: Int) -> String {
        String(format: "App %02d", number)
    }

    @Test("launch prints Started with the window count")
    func startedOutput() async {
        let script =
            Self.listing([Self.xcode, Self.notes]) + [.message(.launchReply(2, Self.notesRunning))]

        let (outcome, link) = await Self.launch("notes", script)

        #expect(outcome.exitCode == .success)
        #expect(outcome.standardOutput == LaunchFlow.started("Notes", windows: 2) + "\n")
        #expect(outcome.standardError.isEmpty)
        #expect(link.sent == [.hello(.current), .appsRequest(1), .launch(2, Self.notes.target)])
        #expect(link.closeCount == 1)
    }

    @Test("no match fails without candidates")
    func noMatch() async {
        let (outcome, link) = await Self.launch("xyz", Self.listing([Self.xcode, Self.notes]))

        #expect(outcome == CLIRunner.outcome(for: .noInstalledApp("xyz")))
        #expect(link.sent == [.hello(.current), .appsRequest(1)])
        #expect(link.closeCount == 1)
    }

    @Test("several matches name each candidate's file and folder, and launch nothing")
    func twoCopies() async {
        let (outcome, link) = await Self.launch(
            "xcode", Self.listing([Self.notes, Self.xcode, Self.homeXcode]))

        #expect(outcome.exitCode == .failure)
        #expect(outcome.standardOutput.isEmpty)
        #expect(
            outcome.standardError
                == "sashwire: " + LaunchFlow.ambiguous("xcode", count: 2) + "\n"
                + "  Xcode  Xcode.app  \(AppFolder.applications.displayPath)\n"
                + "  Xcode  Xcode.app  \(AppFolder.home.displayPath)\n"
        )
        #expect(link.sent == [.hello(.current), .appsRequest(1)])
        #expect(link.closeCount == 1)
    }

    @Test("several matches list up to 10 candidates")
    func candidates() async {
        let (outcome, _) = await Self.launch("app", Self.listing(Self.numberedApps(12)))

        let lines = (1...10).map { number in
            let name = Self.appName(number)
            return "  \(name)  \(name).app  \(AppFolder.applications.displayPath)\n"
        }
        #expect(outcome.exitCode == .failure)
        #expect(
            outcome.standardError
                == "sashwire: " + LaunchFlow.ambiguous("app", count: 12) + "\n"
                + lines.joined() + LaunchFlow.more(2) + "\n"
        )
    }

    @Test("ten candidates are all listed, with no more line")
    func tenCandidates() async {
        let (outcome, _) = await Self.launch("app", Self.listing(Self.numberedApps(10)))

        let lines = outcome.standardError.split(separator: "\n")
        #expect(lines.count == 11)
        #expect(lines.last == "  App 10  App 10.app  \(AppFolder.applications.displayPath)")
    }

    @Test("candidates are fitted")
    func candidatesFitted() async {
        let hostile = AppFixtures.installed("Bad\u{1B}[2JApp", "Bad\u{1B}]0;x\u{07}.app")
        let long = AppFixtures.installed(
            "Bad" + String(repeating: "x", count: 300),
            "Bad" + String(repeating: "y", count: 300) + ".app",
            in: .utilities
        )

        let (outcome, _) = await Self.launch("bad", Self.listing([hostile, long]))

        let longName = "Bad" + String(repeating: "x", count: 36) + "…"
        let longFile = "Bad" + String(repeating: "y", count: 36) + "…"
        #expect(
            outcome.standardError
                == "sashwire: " + LaunchFlow.ambiguous("bad", count: 2) + "\n"
                + "  Bad[2JApp  Bad]0;x.app  \(AppFolder.applications.displayPath)\n"
                + "  \(longName)  \(longFile)  \(AppFolder.utilities.displayPath)\n"
        )
    }

    @Test("the launch messages are fitted and counted")
    func fixedText() {
        let long = String(repeating: "x", count: 300)

        #expect(LaunchFlow.started("Notes", windows: 1) == "Started Notes (1 window).")
        #expect(LaunchFlow.started("Notes", windows: 2) == "Started Notes (2 windows).")
        #expect(LaunchFlow.started("N\u{1B}[2Jotes", windows: 1) == "Started N[2Jotes (1 window).")
        #expect(
            LaunchFlow.started(long, windows: 1)
                == "Started \(String(repeating: "x", count: 39))… (1 window)."
        )
        #expect(LaunchFlow.ambiguous("xc", count: 3) == "'xc' matches 3 apps:")
        #expect(LaunchFlow.ambiguous("x\u{1B}[2Jc", count: 3) == "'x[2Jc' matches 3 apps:")
        #expect(LaunchFlow.more(4) == "  …and 4 more")
    }

    @Test("the app's refusal to launch is printed as its message")
    func launchRefused() async {
        let refusal = ErrorReply(code: .internal, message: "Notes started but has no window yet.")
        let script = Self.listing([Self.notes]) + [.message(.error(refusal))]

        let (outcome, link) = await Self.launch("Notes", script)

        #expect(outcome == CLIRunner.outcome(for: .server(refusal)))
        #expect(link.closeCount == 1)
    }

    @Test(
        "a reply other than the one asked for is unexpected",
        arguments: [
            [Message.hello(.current), .listReply(1, [])],
            [Message.hello(.current), .appsReply(1, [AppFixtures.installed("Notes", "Notes.app")])]
                + [.listReply(2, [])],
        ]
    )
    func unexpectedReply(replies: [Message]) async {
        let (outcome, link) = await Self.launch("notes", replies.map { .message($0) })

        #expect(outcome == CLIRunner.outcome(for: .unexpectedReply))
        #expect(link.closeCount == 1)
    }

    // A request the app leaves unanswered: what the app sends before it
    // goes silent, and what the CLI has sent by then.
    struct Unanswered: Sendable {
        let script: [FakeLink.Incoming]
        let sent: [Message]
    }

    static let unanswered = [
        Unanswered(
            script: [.message(.hello(.current))], sent: [.hello(.current), .appsRequest(1)]),
        Unanswered(
            script: listing([notes]),
            sent: [.hello(.current), .appsRequest(1), .launch(2, notes.target)]),
    ]

    // The limit times each answer: the hello, which is in at once, then
    // each request's reply. Stepping the last of those sleeps, once its
    // request is sent, runs its time out.
    @Test("an app that doesn't answer a request in time is given up on", arguments: unanswered)
    func noAnswerInTime(unanswered: Unanswered) async {
        let link = FakeLink(unanswered.script, then: .staysOpen)
        let answerTimer = FakeSleeper(.stepped)
        let environment = EnvironmentFixtures.environment(
            EnvironmentFixtures.connecting(to: link), answerTimer: answerTimer)
        async let outcome = LaunchFlow(environment: environment).run("Notes")

        // One for the hello, one for each request sent.
        let waits = unanswered.sent.count
        await answerTimer.waitForParks(waits)
        let sent = unanswered.sent
        await link.waitForSent { $0 == sent }
        answerTimer.advance()

        #expect(await outcome == CLIRunner.outcome(for: .noAnswer))
        #expect(answerTimer.recorded == Array(repeating: AnswerLimit.duration, count: waits))
        #expect(link.sent == unanswered.sent)
        #expect(link.closeCount == 1)
    }

    @Test("an app that never starts listening is reported after the wait")
    func notRunning() async {
        let environment = EnvironmentFixtures.environment(
            FakeTransport([]), runner: FakeRunner([0]))

        let outcome = await LaunchFlow(environment: environment).run("Notes")

        #expect(outcome == CLIRunner.outcome(for: .appNotRunning))
    }

    @Test("launch never touches the terminal")
    func leavesTerminalAlone() async {
        let terminal = FakeTerminal(
            .size(TerminalWindowSize(rows: 24, columns: 80, pixelWidth: 800, pixelHeight: 480)))
        let link = FakeLink(
            Self.listing([Self.notes]) + [.message(.launchReply(2, Self.notesRunning))])
        let environment = CLIEnvironment(
            transport: EnvironmentFixtures.connecting(to: link),
            runner: FakeRunner([]),
            sleeper: FakeSleeper(.immediate),
            answerTimer: FakeSleeper(.never),
            questionTimer: FakeSleeper(.never),
            questionLead: FixedQuestionLead(.zero),
            stopwatch: FakeStopwatch(),
            timingLog: RecordingTimingLog(),
            terminal: terminal,
            sshConnection: nil,
            resolvedExecutable: nil,
            userID: EnvironmentFixtures.userID
        )

        let outcome = await LaunchFlow(environment: environment).run("Notes")

        #expect(outcome.exitCode == .success)
        #expect(terminal.calls.isEmpty)
        #expect(terminal.written.isEmpty)
    }
}
