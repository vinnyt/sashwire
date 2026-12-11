import SashwireCore
import Synchronization

/// Connects to Sashwire.app, starting it if it isn't running, and checks
/// that the program answering is Sashwire.app before anything is sent.
///
///     connect ── listening ──────────────────────────> check
///        └─ not running -> start app -> (sleep, connect) × 20 -> check
///
///     check: read the server's end -> read the app's hello -> read it again
///
/// The hello has `AnswerLimit`'s time to come.
///
/// macOS names the process at the server's end by the one that last used
/// it, even by a write that failed. Read as the connection is made, that
/// is the listener, or whatever last wrote to it: a program can start the
/// real app with its own listening socket as the app's standard error.
/// So the end is read again once the app's first message, its hello, has
/// arrived (the app sends it before reading anything): then it names the
/// process that wrote the hello. Both readings must pass `ServerPolicy`
/// and name one process, or the link is closed and refused. Nothing is
/// sent before then, and the hello is handed on as the link's first
/// message.
///
/// Every connection, including one made after starting the app, is
/// checked so.
public struct Connector: Sendable {
    /// How long the app has to start listening after it is started.
    public static let launchWait: Duration = .seconds(5)

    /// How long to wait between connection attempts while the app starts.
    public static let retryInterval: Duration = .milliseconds(250)

    // Attempts after starting the app: `launchWait` in `retryInterval`s.
    private static let retryRounds = Int(launchWait / retryInterval)

    // How one connection attempt ended.
    private enum Attempt {
        case connected(ConnectedServer)
        case notRunning
    }

    private let environment: CLIEnvironment

    /// A connector for a CLI running in `environment`.
    public init(environment: CLIEnvironment) {
        self.environment = environment
    }

    /// A connection to Sashwire.app, which has passed the checks. Throws
    /// `.launchFailed` when the app couldn't be started, `.appNotRunning`
    /// when it didn't listen within `launchWait`, `.untrustedServer` when
    /// the listener failed the checks, `.noAnswer` when its hello didn't
    /// come within `AnswerLimit.duration`, and `.connectionLost` when
    /// connecting failed for another reason.
    public func connect() async throws(CLIFailure) -> any ServerLink {
        if case .connected(let server) = try await attempt() {
            return try await verified(server)
        }

        let launch = await AppStarter(runner: environment.runner)
            .start(resolvedExecutable: environment.resolvedExecutable)
        guard launch == .started else {
            throw .launchFailed
        }

        return try await verified(try await waitForListener())
    }

    // Sleeps then connects, up to `retryRounds` times. A sleep that throws,
    // as when the task is cancelled, ends the wait.
    private func waitForListener() async throws(CLIFailure) -> ConnectedServer {
        for _ in 0..<Self.retryRounds {
            do {
                try await environment.sleeper.sleep(for: Self.retryInterval)
            } catch {
                break
            }

            if case .connected(let server) = try await attempt() {
                return server
            }
        }

        throw .appNotRunning
    }

    // One connection attempt. Only "not running" is worth retrying.
    private func attempt() async throws(CLIFailure) -> Attempt {
        do {
            return .connected(try await environment.transport.connect())
        } catch {
            switch error {
            case .notRunning:
                return .notRunning
            case .failed:
                throw .connectionLost
            }
        }
    }

    // `server`'s link, giving the app's hello first, once the server's end
    // passes `ServerPolicy` as the connection was made and once that hello
    // is in. Otherwise the link is closed, nothing having been sent; an
    // untrusted listener isn't read from either. An end that can't be read
    // once the hello is in, as when the app has closed it, is
    // `.closedBeforeCheck`.
    private func verified(_ server: ConnectedServer) async throws(CLIFailure) -> any ServerLink {
        let policy = ServerPolicy(ownerUID: environment.userID)
        // Read as the transport made the connection, before any await: an
        // await between connecting and reading would give a program that
        // started the real app on its socket time to answer as the app.
        guard policy.evaluate(server.connected?.facts) == .trusted else {
            await server.link.close()
            throw .untrustedServer
        }

        let (hello, answered) = try await firstMessage(of: server)
        guard let answered else {
            await server.link.close()
            throw .closedBeforeCheck
        }

        guard policy.evaluate(connected: server.connected, answered: answered) == .trusted else {
            await server.link.close()
            throw .untrustedServer
        }

        return VerifiedLink(server.link, first: hello)
    }

    // The app's first message, and the server's end read again as it
    // comes in. A read that fails, or doesn't end within
    // `AnswerLimit.duration`, closes the link and is reported as `AppLink`
    // reports it; nothing has been sent. The link is closed through an
    // `AppLink`, which closes it only once, though the limit may close it
    // first.
    private func firstMessage(of server: ConnectedServer) async throws(CLIFailure)
        -> (Message, ServerReading?)
    {
        let closer = AppLink(server.link)
        do throws(CLIFailure) {
            return try await AnswerLimit(timer: environment.answerTimer).answer(from: closer) {
                () throws(CLIFailure) in
                let hello = try await Self.read(server.link)
                // At once, before even the limit's timer is stopped: the
                // reading now names whoever wrote that message.
                return (hello, server.peer.reading())
            }
        } catch {
            await closer.close()
            throw error
        }
    }

    // The next message on `link`, its failures as `AppLink` reports them.
    private static func read(_ link: any ServerLink) async throws(CLIFailure) -> Message {
        let received: Message?
        do {
            received = try await link.receive()
        } catch {
            throw AppLink.failure(reading: error)
        }

        guard let received else {
            throw .serverClosed
        }

        return received
    }
}

/// A link whose first message was read while the connector checked who
/// wrote it: `receive()` gives that message first, then reads on.
private final class VerifiedLink: ServerLink {
    private let link: any ServerLink
    private let first: Mutex<Message?>

    init(_ link: any ServerLink, first message: Message) {
        self.link = link
        first = Mutex(message)
    }

    func send(_ message: Message) async throws {
        try await link.send(message)
    }

    func receive() async throws -> Message? {
        let held = first.withLock { first in
            defer { first = nil }
            return first
        }
        if let held {
            return held
        }

        return try await link.receive()
    }

    func close() async {
        await link.close()
    }
}
