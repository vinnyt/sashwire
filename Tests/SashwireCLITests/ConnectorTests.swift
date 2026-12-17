import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

@Suite("Connector", .timeLimit(.minutes(1)))
struct ConnectorTests {
    private static let userID: UInt32 = 501
    private static let trusted = FakeServerPeer.sashwire(uid: userID)
    private static let retry = Duration.milliseconds(250)
    private static let openByBundleID = ["/usr/bin/open", "-g", "-b", "org.vinnyt.sashwire"]

    // An app that sends its hello, then waits.
    private static func app() -> FakeLink {
        FakeLink([.message(.hello(.current))], then: .staysOpen)
    }

    // A connection to `link`, whose server's end reads as `readings`.
    private static func server(_ link: FakeLink, _ readings: [ServerReading?] = [trusted])
        -> FakeTransport.Attempt
    {
        .connects(ConnectedServer(link: link, peer: FakeServerPeer(readings, link: link)))
    }

    // A connector for user 501 running a CLI outside the app bundle, whose
    // wait for the app's hello is timed by `answerTimer`.
    private static func connector(
        _ transport: FakeTransport,
        runner: FakeRunner = FakeRunner([0]),
        sleeper: FakeSleeper = FakeSleeper(.immediate),
        answerTimer: FakeSleeper = FakeSleeper(.never)
    ) -> Connector {
        Connector(
            environment: CLIEnvironment(
                transport: transport,
                runner: runner,
                sleeper: sleeper,
                answerTimer: answerTimer,
                questionTimer: FakeSleeper(.never),
                questionLead: FixedQuestionLead(.zero),
                stopwatch: FakeStopwatch(),
                timingLog: RecordingTimingLog(),
                terminal: FakeTerminal(.notATerminal),
                sshConnection: nil,
                resolvedExecutable: nil,
                userID: userID
            )
        )
    }

    @Test("a running, trusted app is connected at the first try")
    func firstTryConnects() async throws {
        let link = Self.app()
        let runner = FakeRunner([])
        let sleeper = FakeSleeper(.immediate)
        let transport = FakeTransport([Self.server(link)])

        let connected = try await Self.connector(transport, runner: runner, sleeper: sleeper)
            .connect()

        #expect(try await connected.receive() == .hello(.current))
        #expect(runner.commands.isEmpty)
        #expect(sleeper.recorded.isEmpty)
        #expect(link.closeCount == 0)
    }

    @Test("an app that isn't running is started once, then retried until it listens")
    func launchesThenRetries() async throws {
        let link = Self.app()
        let runner = FakeRunner([0])
        let sleeper = FakeSleeper(.immediate)
        let transport = FakeTransport([.fails(.notRunning), .fails(.notRunning), Self.server(link)])

        let connected = try await Self.connector(transport, runner: runner, sleeper: sleeper)
            .connect()

        #expect(try await connected.receive() == .hello(.current))
        #expect(runner.commands == [Self.openByBundleID])
        #expect(sleeper.recorded == [Self.retry, Self.retry])
    }

    @Test("the connector gives up when the app doesn't listen within 5 seconds")
    func givesUpAfterFiveSeconds() async {
        let runner = FakeRunner([0])
        let sleeper = FakeSleeper(.immediate)
        let transport = FakeTransport([])

        await #expect(throws: CLIFailure.appNotRunning) {
            try await Self.connector(transport, runner: runner, sleeper: sleeper).connect()
        }
        #expect(transport.attempts == 21)
        #expect(sleeper.recorded == Array(repeating: Self.retry, count: 20))
        #expect(runner.commands.count == 1)
    }

    @Test("an app that can't be started is reported without waiting")
    func launchFailure() async {
        let sleeper = FakeSleeper(.immediate)
        let transport = FakeTransport([])

        await #expect(throws: CLIFailure.launchFailed) {
            try await Self.connector(transport, runner: FakeRunner([1, 1]), sleeper: sleeper)
                .connect()
        }
        #expect(transport.attempts == 1)
        #expect(sleeper.recorded.isEmpty)
    }

    @Test("a connection that fails for another reason isn't retried")
    func otherFailureNotRetried() async {
        let runner = FakeRunner([0])
        let sleeper = FakeSleeper(.immediate)
        let transport = FakeTransport([.fails(.failed)])

        await #expect(throws: CLIFailure.connectionLost) {
            try await Self.connector(transport, runner: runner, sleeper: sleeper).connect()
        }
        #expect(transport.attempts == 1)
        #expect(runner.commands.isEmpty)
        #expect(sleeper.recorded.isEmpty)
    }

    @Test("a connection that fails for another reason while waiting ends the wait")
    func otherFailureWhileWaiting() async {
        let sleeper = FakeSleeper(.immediate)
        let transport = FakeTransport([.fails(.notRunning), .fails(.failed)])

        await #expect(throws: CLIFailure.connectionLost) {
            try await Self.connector(transport, sleeper: sleeper).connect()
        }
        #expect(transport.attempts == 2)
        #expect(sleeper.recorded == [Self.retry])
    }

    @Test("a sleep that throws ends the wait")
    func sleepFailureEndsWait() async {
        let transport = FakeTransport([])

        await #expect(throws: CLIFailure.appNotRunning) {
            try await Self.connector(transport, sleeper: FakeSleeper(.failing)).connect()
        }
        #expect(transport.attempts == 1)
    }

    @Test("an app that sends no hello within the limit is given up on, nothing sent")
    func noHelloInTime() async {
        let link = FakeLink([], then: .staysOpen)
        let answerTimer = FakeSleeper(.immediate)
        let transport = FakeTransport([Self.server(link)])

        await #expect(throws: CLIFailure.noAnswer) {
            try await Self.connector(transport, answerTimer: answerTimer).connect()
        }
        #expect(answerTimer.recorded == [AnswerLimit.duration])
        #expect(link.attempted.isEmpty)
        #expect(link.closeCount == 1)
    }

    @Test(
        "an untrusted listener is closed before anything is sent or read",
        arguments: [
            FakeServerPeer.reading(
                token: 1,
                ServerFacts(
                    uid: userID,
                    signature: .failsRequirement(
                        teamID: "ABCDE12345", identifier: "org.example.sashwire"))
            ),
            FakeServerPeer.sashwire(uid: 0),
            nil,
        ] as [ServerReading?]
    )
    func untrustedServerRefused(reading: ServerReading?) async {
        let link = Self.app()
        let transport = FakeTransport([Self.server(link, [reading])])

        await #expect(throws: CLIFailure.untrustedServer) {
            try await Self.connector(transport).connect()
        }
        #expect(link.closeCount == 1)
        #expect(link.attempted.isEmpty)
        #expect(link.receiveCount == 0)
    }

    @Test("a listener found after starting the app is checked too")
    func untrustedAfterLaunch() async {
        let link = Self.app()
        let impostor = FakeServerPeer.reading(
            token: 1, ServerFacts(uid: Self.userID, signature: .unsigned))
        let transport = FakeTransport([.fails(.notRunning), Self.server(link, [impostor])])

        await #expect(throws: CLIFailure.untrustedServer) {
            try await Self.connector(transport).connect()
        }
        #expect(link.closeCount == 1)
        #expect(link.attempted.isEmpty)
    }
}
