import SashwireAppCore
import SashwireCLI
import SashwireCore
import SashwirePOSIX
import Synchronization

/// A `Transport` whose every connection is a real Unix socket pair: the
/// CLI gets one end as a `ServerLink`, and an `AppSession` serves the
/// other, with the dependencies and verifier a test gives it. The listener
/// is always reported as Sashwire.app, running as the user a test names.
///
///     CLI ── ServerLink ── MessageSocket ═ pair ═ MessageSocket ── Connection ── AppSession
///
/// The app end is wrapped by `appEnd`, so a test can use the production
/// adapter (SashwireMac's `SocketConnection`) without this target
/// depending on SashwireMac. The CLI end is wrapped as the `sashwire`
/// executable's `SocketLink` does it, which an executable target can't
/// share.
public final class PairTransport: Transport {
    /// Wraps the app's end of a pair as the session's connection.
    public typealias AppEnd = @Sendable (MessageSocket) -> any Connection

    private struct State {
        var sockets: [MessageSocket] = []
        var sessions: [Task<Void, Never>] = []
    }

    private let reading: ServerReading
    private let verifier: any PeerVerifier
    private let dependencies: SessionDependencies
    private let appEnd: AppEnd
    private let state = Mutex(State())

    /// A transport to a trusted listener of user `userID`, whose sessions
    /// see a CLI `verifier` describes and use `dependencies`; `appEnd`
    /// wraps their end of each pair.
    public init(
        userID: UInt32,
        verifier: any PeerVerifier,
        dependencies: SessionDependencies,
        appEnd: @escaping AppEnd
    ) {
        reading = FakeServerPeer.sashwire(uid: userID)
        self.verifier = verifier
        self.dependencies = dependencies
        self.appEnd = appEnd
    }

    /// One end of a new socket pair, with a session started on the other.
    /// `.failed` when the pair can't be made.
    public func connect() async throws(ConnectFailure) -> ConnectedServer {
        let pair: (UnixSocket, UnixSocket)
        do throws(SystemError) {
            pair = try UnixSocket.pair()
        } catch {
            throw .failed
        }

        let cliEnd = MessageSocket(pair.0)
        let appSocket = MessageSocket(pair.1)
        let session = AppSession(
            connection: appEnd(appSocket), verifier: verifier, dependencies: dependencies)
        let serving = Task { await session.run() }
        state.withLock { state in
            state.sockets += [cliEnd, appSocket]
            state.sessions.append(serving)
        }
        return ConnectedServer(
            link: MessageLink(socket: cliEnd), peer: FakeServerPeer([reading]))
    }

    /// Returns once every session has ended on its own, which `run()` does
    /// only after everything it started has stopped; then closes both ends
    /// of every pair, which the CLI and the sessions should have done.
    public func finish() async {
        let (sessions, sockets) = state.withLock { ($0.sessions, $0.sockets) }
        for session in sessions {
            await session.value
        }
        for socket in sockets {
            socket.close()
        }
    }
}

/// Wire messages to and from the app over the CLI's end of a pair.
private struct MessageLink: ServerLink {
    let socket: MessageSocket

    /// Sends `message`.
    func send(_ message: Message) async throws {
        try await socket.send(message)
    }

    /// The next message, or nil once the app closed the connection.
    func receive() async throws -> Message? {
        try await socket.receive()
    }

    /// Closes the CLI's end.
    func close() async {
        socket.close()
    }
}
