import Foundation
import SashwireTestSupport
import Testing

@testable import SashwireCLI
@testable import SashwireCore

@Suite("List flow", .timeLimit(.minutes(1)))
struct ListFlowTests {
    private static let sshRefusal =
        "sashwire must run inside an SSH session to this Mac (not inside tmux or screen)."

    private static let denial = ErrorReply(code: .notAllowed, message: sshRefusal)

    // `sashwire list` against an app that does `script`, then hangs up.
    private static func list(
        _ script: [FakeLink.Incoming],
        sending: FakeLink.Sending = .succeeds
    ) async -> (outcome: CLIOutcome, link: FakeLink) {
        let link = FakeLink(script, sending: sending)
        let transport = EnvironmentFixtures.connecting(to: link)
        let outcome = await ListFlow(environment: EnvironmentFixtures.environment(transport)).run()
        return (outcome, link)
    }

    @Test("the app's windows are printed one per line, and the link is closed")
    func printsWindows() async {
        let reply = Message.listReply(1, [AppFixtures.safari, AppFixtures.notes(7, "Groceries")])

        let (outcome, link) = await Self.list([.message(.hello(.current)), .message(reply)])

        #expect(outcome.exitCode == .success)
        #expect(outcome.standardOutput == "42\tSafari\tGitHub\n7\tNotes\tGroceries\n")
        #expect(outcome.standardError.isEmpty)
        #expect(link.sent == [.hello(.current), .listRequest(1)])
        #expect(link.closeCount == 1)
    }

    @Test("no windows print nothing and succeed")
    func noWindowsPrintNothing() async {
        let (outcome, _) = await Self.list([
            .message(.hello(.current)), .message(.listReply(1, [])),
        ])

        #expect(outcome == CLIOutcome(exitCode: .success, standardOutput: "", standardError: ""))
    }

    @Test("the app's reason for refusing is printed")
    func deniedPrintsReason() async {
        let (outcome, link) = await Self.list([
            .message(.hello(.current)), .message(.error(Self.denial)),
        ])

        #expect(outcome.exitCode == .failure)
        #expect(outcome.standardOutput.isEmpty)
        #expect(outcome.standardError == "sashwire: \(Self.sshRefusal)\n")
        #expect(link.closeCount == 1)
    }

    @Test("the app's reason is printed even when sending to it failed")
    func reasonSurvivesSendFailure() async {
        let (outcome, link) = await Self.list(
            [.message(.hello(.current)), .message(.error(Self.denial))],
            sending: .failsAfter(0)
        )

        #expect(outcome.exitCode == .failure)
        #expect(outcome.standardError == "sashwire: \(Self.sshRefusal)\n")
        #expect(link.attempted == [.hello(.current), .listRequest(1)])
    }

    @Test("the app's reason reaches the terminal inert")
    func reasonIsInert() async {
        let hostile = ErrorReply(code: .notAllowed, message: "Off\u{1B}[2J")

        let (outcome, _) = await Self.list([.message(.hello(.current)), .message(.error(hostile))])

        #expect(outcome.standardError == "sashwire: Off[2J\n")
    }

    @Test("a newer app asks for a newer sashwire")
    func newerApp() async {
        let (outcome, link) = await Self.list([.failure(WireError.versionMismatch(peer: 3))])

        #expect(outcome.exitCode == .failure)
        #expect(
            outcome.standardError
                == "sashwire: this sashwire is older than Sashwire.app (protocol 2 vs 3). "
                + "Use Sashwire.app/Contents/Helpers/sashwire or reinstall the command-line tool.\n"
        )
        #expect(link.closeCount == 1)
    }

    @Test("an older app is to be reopened")
    func olderApp() async {
        let (outcome, _) = await Self.list([.failure(WireError.versionMismatch(peer: 1))])

        #expect(outcome.exitCode == .failure)
        #expect(
            outcome.standardError
                == "sashwire: Sashwire.app is older than this sashwire (protocol 1 vs 2). "
                + "Quit Sashwire.app and open it again.\n"
        )
    }

    @Test("an app that hangs up before replying is reported as closed")
    func serverClosedEarly() async {
        let (outcome, link) = await Self.list([.message(.hello(.current))])

        #expect(outcome.exitCode == .failure)
        #expect(outcome.standardError == "sashwire: Sashwire.app closed the connection.\n")
        #expect(link.closeCount == 1)
    }

    // The limit's first sleep times the hello, which is in at once; its
    // second, the list. Stepping that one, once the request is sent, runs
    // the time out.
    @Test("an app that doesn't answer the list request in time is given up on")
    func noListInTime() async {
        let link = FakeLink([.message(.hello(.current))], then: .staysOpen)
        let answerTimer = FakeSleeper(.stepped)
        let environment = EnvironmentFixtures.environment(
            EnvironmentFixtures.connecting(to: link), answerTimer: answerTimer)
        async let outcome = ListFlow(environment: environment).run()

        await answerTimer.waitForParks(2)
        await link.waitForSent { $0 == [.hello(.current), .listRequest(1)] }
        answerTimer.advance()

        #expect(await outcome == CLIRunner.outcome(for: .noAnswer))
        #expect(answerTimer.recorded == [AnswerLimit.duration, AnswerLimit.duration])
        #expect(link.sent == [.hello(.current), .listRequest(1)])
        #expect(link.closeCount == 1)
    }

    @Test("a reply other than the list is unexpected")
    func unexpectedReply() async {
        let status = Status(
            remoteViewing: .allowed, screenRecording: .granted, accessibility: .granted)

        let (outcome, link) = await Self.list([
            .message(.hello(.current)), .message(.status(status)),
        ])

        #expect(outcome.exitCode == .failure)
        #expect(outcome.standardError == "sashwire: Sashwire.app sent an unexpected reply.\n")
        #expect(link.closeCount == 1)
    }

    @Test("a read that fails loses the connection")
    func readFailure() async {
        let (outcome, _) = await Self.list([
            .message(.hello(.current)), .socketFailure(ECONNRESET),
        ])

        #expect(outcome.standardError == "sashwire: lost the connection to Sashwire.app.\n")
    }

    @Test("an app that never starts listening is reported after the wait")
    func notRunning() async {
        let environment = EnvironmentFixtures.environment(
            FakeTransport([]), runner: FakeRunner([0]))

        let outcome = await ListFlow(environment: environment).run()

        #expect(outcome.exitCode == .failure)
        #expect(outcome.standardOutput.isEmpty)
        #expect(
            outcome.standardError
                == "sashwire: Sashwire.app isn't running and didn't start within 5 seconds. "
                + "Open it on the Mac, then try again.\n"
        )
    }

    @Test("a listener that isn't Sashwire.app is refused before anything is sent")
    func untrustedServer() async {
        let link = FakeLink([.message(.hello(.current)), .message(.listReply(1, []))])
        let impostor = FakeServerPeer.reading(
            token: 1,
            ServerFacts(
                uid: EnvironmentFixtures.userID,
                signature: .failsRequirement(
                    teamID: "ABCDE12345", identifier: "org.example.impostor")))
        let transport = EnvironmentFixtures.connecting(to: link, readings: [impostor])

        let outcome = await ListFlow(environment: EnvironmentFixtures.environment(transport)).run()

        #expect(outcome.exitCode == .failure)
        #expect(
            outcome.standardError
                == "sashwire: the program listening on Sashwire's socket isn't Sashwire.app. "
                + "Quit it, then open Sashwire.app.\n"
        )
        #expect(link.attempted.isEmpty)
        #expect(link.closeCount == 1)
    }
}
