import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

extension ShowFlowEntryTests {
    // The limit on each of the app's answers covers what a show asks
    // before it touches the terminal: the hello, then the list it finds
    // the window in. The session after that streams, with no limit.
    @Suite("Show flow: answer limit", .timeLimit(.minutes(1)))
    struct AnswerWaits {
        // The limit's first sleep times the hello, which is in at once;
        // its second, the list. Stepping that one, once the request is
        // sent, runs the time out.
        @Test("a show whose app doesn't answer the window lookup in time is given up on")
        func noListInTime() async {
            let link = FakeLink([.message(.hello(.current))], then: .staysOpen)
            let answerTimer = FakeSleeper(.stepped)
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let environment = CLIEnvironment(
                transport: EnvironmentFixtures.connecting(to: link), runner: FakeRunner([]),
                sleeper: FakeSleeper(.never), answerTimer: answerTimer,
                questionTimer: FakeSleeper(.never), questionLead: FixedQuestionLead(.zero),
                stopwatch: FakeStopwatch(), timingLog: RecordingTimingLog(), terminal: terminal,
                sshConnection: ShowRig.sshConnection, resolvedExecutable: nil,
                userID: EnvironmentFixtures.userID)
            async let outcome = CLIRunner.run(["show", "Safari"], environment: environment)

            await answerTimer.waitForParks(2)
            await link.waitForSent { $0 == [.hello(.current), .listRequest(1)] }
            answerTimer.advance()

            #expect(await outcome == ShowRig.failure(CLIFailure.noAnswer.message))
            #expect(link.sent == [.hello(.current), .listRequest(1)])
            #expect(link.closeCount == 1)
            #expect(terminal.calls.isEmpty)
            #expect(terminal.written.isEmpty)
        }

        @Test("once the window is found, the session waits on the app with no limit")
        func noLimitOnceShown() async {
            let rig = ShowRig()
            async let outcome = rig.run()

            await rig.answerProbe()
            // The limit's sleeps for the hello and the list, both stopped
            // before the session started.
            let recorded = rig.answerTimer.recorded
            let cancelled = rig.answerTimer.cancelledCount
            rig.terminal.type(ShowRig.quitKeys(.legacy))

            #expect(await outcome == ShowRig.quit)
            #expect(recorded == [AnswerLimit.duration, AnswerLimit.duration])
            #expect(cancelled == 2)
            #expect(rig.answerTimer.recorded.count == 2)
        }
    }
}
