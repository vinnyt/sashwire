import SashwireCLI
import SashwireCore
import SashwireTestSupport

// CLI environments for the tests that run whole commands: user 501, a CLI
// outside the app bundle, no terminal.
enum EnvironmentFixtures {
    static let userID: UInt32 = 501

    // A listener that is Sashwire.app, running as `userID`.
    static let trusted = FakeServerPeer.sashwire(uid: userID)

    // A transport whose first attempt connects to `link`, whose server's
    // end reads as `readings`.
    static func connecting(to link: FakeLink, readings: [ServerReading?] = [trusted])
        -> FakeTransport
    {
        FakeTransport([.connects(ConnectedServer(link: link, peer: FakeServerPeer(readings)))])
    }

    // The environment of a run that reaches the app through `transport`,
    // with no terminal unless a test gives one. By default the limit on
    // each of the app's answers never runs out.
    static func environment(
        _ transport: FakeTransport,
        runner: FakeRunner = FakeRunner([]),
        sleeper: FakeSleeper = FakeSleeper(.immediate),
        answerTimer: FakeSleeper = FakeSleeper(.never),
        terminal: FakeTerminal = FakeTerminal(.notATerminal)
    ) -> CLIEnvironment {
        CLIEnvironment(
            transport: transport,
            runner: runner,
            sleeper: sleeper,
            answerTimer: answerTimer,
            questionTimer: FakeSleeper(.never),
            questionLead: FixedQuestionLead(.zero),
            stopwatch: FakeStopwatch(),
            timingLog: RecordingTimingLog(),
            terminal: terminal,
            sshConnection: nil,
            resolvedExecutable: nil,
            userID: userID
        )
    }
}
