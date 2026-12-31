import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

extension ShowFlowEntryTests {
    // What a show sends before the program on Sashwire's socket is known
    // to be Sashwire.app: nothing.
    @Suite("Show flow: connecting", .timeLimit(.minutes(1)))
    struct Connecting {
        // The listener read as Sashwire.app when connecting, but the hello
        // came from another process: the reviewer's attack, where a program
        // listening on its own socket had started the real app with that
        // socket as its standard error, so the app's log lines marked it.
        @Test("a show whose hello came from another process sends nothing and leaves the terminal")
        func otherWriterGetsNothing() async {
            let link = FakeLink([
                .message(.hello(.current)), .message(.listReply(1, [AppFixtures.safari])),
            ])
            let impostor = FakeServerPeer.reading(
                token: 2, ServerFacts(uid: EnvironmentFixtures.userID, signature: .unsigned))
            let transport = EnvironmentFixtures.connecting(
                to: link, readings: [EnvironmentFixtures.trusted, impostor])
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            terminal.type("secret\r")
            let environment = CLIEnvironment(
                transport: transport, runner: FakeRunner([]),
                sleeper: FakeSleeper(.never), answerTimer: FakeSleeper(.never),
                questionTimer: FakeSleeper(.never), questionLead: FixedQuestionLead(.zero),
                stopwatch: FakeStopwatch(),
                timingLog: RecordingTimingLog(), terminal: terminal,
                sshConnection: "10.0.0.12 50000 10.0.0.2 22",
                resolvedExecutable: nil, userID: EnvironmentFixtures.userID)

            let outcome = await CLIRunner.run(["show", "Safari"], environment: environment)

            #expect(
                outcome
                    == ShowRig.failure(
                        "the program listening on Sashwire's socket isn't Sashwire.app. "
                            + "Quit it, then open Sashwire.app."))
            #expect(link.attempted.isEmpty)
            #expect(link.closeCount == 1)
            #expect(terminal.rawModeCount == 0)
            #expect(terminal.written.isEmpty)
        }
    }
}
