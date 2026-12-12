import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

// How the connector checks the program that answers on Sashwire's socket:
// the server's end read as the connection is made, then again once the
// app's hello is in. Connecting and starting the app are in
// ConnectorTests.swift.
@Suite("Connector: checking the app", .timeLimit(.minutes(1)))
struct ConnectorCheckTests {
    private static let userID = EnvironmentFixtures.userID
    private static let trusted = EnvironmentFixtures.trusted

    // An app that sends its hello, then waits.
    private static func app() -> FakeLink {
        FakeLink([.message(.hello(.current))], then: .staysOpen)
    }

    // A connection to `link`, whose server's end reads as `readings`.
    private static func server(
        _ link: FakeLink, _ readings: [ServerReading?] = [trusted]
    ) -> FakeTransport.Attempt {
        .connects(ConnectedServer(link: link, peer: FakeServerPeer(readings, link: link)))
    }

    // A connector for user 501 running a CLI outside the app bundle.
    private static func connector(_ transport: FakeTransport) -> Connector {
        Connector(environment: EnvironmentFixtures.environment(transport))
    }

    // The transport makes it at once after connecting, before any await,
    // so nothing the connector awaits can come between.
    @Test("a connected server reads the server's end once, as it is made")
    func readsAsMade() {
        let link = Self.app()
        let peer = FakeServerPeer([Self.trusted], link: link)

        let server = ConnectedServer(link: link, peer: peer)

        #expect(peer.receivesBeforeReadings == [0])
        #expect(server.connected == Self.trusted)
    }

    @Test("the server's end is read as the connection is made, then once the app's hello is in")
    func readsAgainAfterHello() async throws {
        let link = Self.app()
        let peer = FakeServerPeer([Self.trusted], link: link)
        let transport = FakeTransport([.connects(ConnectedServer(link: link, peer: peer))])

        _ = try await Self.connector(transport).connect()

        #expect(peer.receivesBeforeReadings == [0, 1])
    }

    // An impostor read as the connection was made, then Sashwire.app: the
    // connector judges what was read then, not a reading of its own.
    @Test("the reading taken as the connection was made is the one judged first")
    func judgesReadingAtConnect() async {
        let link = Self.app()
        let impostor = FakeServerPeer.reading(
            token: 2, ServerFacts(uid: Self.userID, signature: .unsigned))
        let transport = FakeTransport([Self.server(link, [impostor, Self.trusted])])

        await #expect(throws: CLIFailure.untrustedServer) {
            try await Self.connector(transport).connect()
        }
        #expect(link.receiveCount == 0)
        #expect(link.attempted.isEmpty)
    }

    // macOS names the process that last used the server's end: once the
    // hello is in, whoever wrote it.
    @Test(
        "a hello written by a process that isn't the Sashwire.app checked at connect is refused",
        arguments: [
            FakeServerPeer.reading(token: 2, ServerFacts(uid: userID, signature: .unsigned)),
            FakeServerPeer.reading(
                token: 2,
                ServerFacts(
                    uid: userID,
                    signature: .failsRequirement(teamID: nil, identifier: "impostor"))),
            FakeServerPeer.sashwire(uid: 0, token: 2),
            FakeServerPeer.sashwire(uid: userID, token: 2),
        ] as [ServerReading?]
    )
    func otherWriterRefused(writer: ServerReading?) async {
        let link = Self.app()
        let transport = FakeTransport([Self.server(link, [Self.trusted, writer])])

        await #expect(throws: CLIFailure.untrustedServer) {
            try await Self.connector(transport).connect()
        }
        #expect(link.attempted.isEmpty)
        #expect(link.closeCount == 1)
    }

    // Whatever the connector awaits after the hello is in gives another
    // process time to use the server's end, and so become the one it
    // names: here, stopping the limit's timer for the hello.
    @Test("the server's end is read again as the hello comes in, before the limit's timer stops")
    func readsAsHelloComes() async throws {
        let link = Self.app()
        let answerTimer = FakeSleeper(.never)
        let peer = ImpostorAfterTimer(timer: answerTimer, before: Self.trusted)
        let transport = FakeTransport([.connects(ConnectedServer(link: link, peer: peer))])
        let environment = EnvironmentFixtures.environment(transport, answerTimer: answerTimer)

        let connected = try await Connector(environment: environment).connect()

        #expect(try await connected.receive() == .hello(.current))
        #expect(answerTimer.cancelledCount == 1)
    }

    // macOS can't name the process at an end that has closed.
    @Test("an app whose end can't be read once its hello is in is reported as closed unchecked")
    func closedBeforeCheck() async {
        let link = Self.app()
        let transport = FakeTransport([Self.server(link, [Self.trusted, nil])])

        await #expect(throws: CLIFailure.closedBeforeCheck) {
            try await Self.connector(transport).connect()
        }
        #expect(link.attempted.isEmpty)
        #expect(link.closeCount == 1)
    }

    @Test("the link handed over gives the app's hello first, then reads on")
    func linkReplaysHello() async throws {
        let link = FakeLink([.message(.hello(.current)), .message(.listReply(1, []))])
        let transport = FakeTransport([Self.server(link)])

        let connected = try await Self.connector(transport).connect()

        #expect(try await connected.receive() == .hello(.current))
        #expect(try await connected.receive() == .listReply(1, []))
        #expect(try await connected.receive() == nil)
    }

    @Test("the link handed over sends and closes over the connection")
    func linkSendsAndCloses() async throws {
        let link = Self.app()
        let transport = FakeTransport([Self.server(link)])

        let connected = try await Self.connector(transport).connect()
        try await connected.send(.listRequest(1))
        await connected.close()

        #expect(link.sent == [.listRequest(1)])
        #expect(link.closeCount == 1)
    }

    @Test(
        "a first read that fails is reported, and nothing is sent",
        arguments: [
            (
                FakeLink.Incoming.failure(WireError.versionMismatch(peer: 1)),
                CLIFailure.versionMismatch(ours: 2, peer: 1)
            ),
            (.socketFailure(ECONNRESET), .connectionLost),
            (.failure(WireError.truncated(bytes: 3)), .connectionLost),
        ] as [(FakeLink.Incoming, CLIFailure)]
    )
    func firstReadFails(incoming: FakeLink.Incoming, failure: CLIFailure) async {
        let link = FakeLink([incoming])
        let transport = FakeTransport([Self.server(link)])

        await #expect(throws: failure) {
            try await Self.connector(transport).connect()
        }
        #expect(link.attempted.isEmpty)
        #expect(link.closeCount == 1)
    }

    @Test("an app that closes before its hello is reported as closed, and nothing is sent")
    func closedBeforeHello() async {
        let link = FakeLink([])
        let transport = FakeTransport([Self.server(link)])

        await #expect(throws: CLIFailure.serverClosed) {
            try await Self.connector(transport).connect()
        }
        #expect(link.attempted.isEmpty)
        #expect(link.closeCount == 1)
    }
}

// A server's end read as `before` until `timer` has had a sleep
// cancelled, then as an impostor: a process that used the end after that.
private struct ImpostorAfterTimer: ServerPeer {
    let timer: FakeSleeper
    let before: ServerReading

    func reading() -> ServerReading? {
        guard timer.cancelledCount > 0 else {
            return before
        }

        return FakeServerPeer.reading(
            token: 2, ServerFacts(uid: EnvironmentFixtures.userID, signature: .unsigned))
    }
}
