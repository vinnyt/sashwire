import Darwin
import SashwireAppCore
import SashwireCodeSign
import SashwireCore
import SashwirePOSIX
import Synchronization

/// Claims Sashwire's socket,
/// `~/Library/Application Support/Sashwire/sashwire.sock`, in the home
/// directory the user database gives this user.
public struct UnixSocketBinder: SocketBinder {
    /// A binder for this user's socket.
    public init() {}

    /// Readies the socket's directory (mode 0700), then binds the socket
    /// (mode 0600) in it; binding relies on the directory being this
    /// user's alone. A program accepting connections on the socket throws
    /// `.liveListener` with its user and its signature against
    /// `CodeRequirements.app`, or nil when those can't be read. Another
    /// program binding the path first (`EADDRINUSE`) throws `.pathTaken`.
    /// Any other failure, including finding no home directory, throws
    /// `.setupFailed`.
    public func bind() async throws(SocketBindError) -> any Listener {
        guard let home = try? SocketLocation.userHome() else {
            throw .setupFailed
        }

        do throws(SocketSetupError) {
            try SocketDirectory.prepare(SocketLocation.directory(home: home))
            return UnixSocketListener(try UnixListener.bind(at: SocketLocation.socket(home: home)))
        } catch {
            throw await Self.bindError(error)
        }
    }

    // `error` as the seam reports it.
    private static func bindError(_ error: SocketSetupError) async -> SocketBindError {
        switch error {
        case .liveListener(let credentials?):
            return .liveListener(await holderFacts(credentials))
        case .liveListener(nil):
            return .liveListener(nil)
        case .system(let failure) where failure.code == EADDRINUSE:
            return .pathTaken
        default:
            return .setupFailed
        }
    }

    // The facts of the program holding the socket, named by its audit
    // token; nil when its signature can't be checked. The check runs on
    // `PeerCheckQueue`.
    private static func holderFacts(_ credentials: PeerCredentials) async -> ServerFacts? {
        let token = credentials.auditToken.bytes
        guard
            let signature = try? await PeerCheckQueue.run({
                try CodeSignature.check(auditToken: token, requirement: CodeRequirements.app)
            })
        else {
            return nil
        }

        return ServerFacts(uid: credentials.uid, signature: signature)
    }
}

/// Sashwire's listening socket, as CLIs' connections.
public final class UnixSocketListener: Listener {
    private let listener: UnixListener

    // Set before the listener is closed, so an accept that fails from then
    // on is known to have failed because of the close.
    private let closed = Mutex(false)

    /// Connections accepted on `listener`, which this closes.
    public init(_ listener: UnixListener) {
        self.listener = listener
    }

    /// The next CLI's connection, with a verifier of the credentials read
    /// at once after accepting it, before any other `await`: XNU reports
    /// the process that last used the peer's end when they are read. The
    /// verifier is nil when they can't be read. Throws `.closed` once
    /// `close()` has been called, and `.transient` for any other failed
    /// accept.
    public func next() async throws(ListenerError) -> IncomingPeer {
        let socket: UnixSocket
        do throws(SystemError) {
            socket = try await listener.accept()
        } catch {
            throw isClosed ? .closed : .transient
        }

        let credentials = try? socket.peerCredentials()

        // Accepted while closing: nothing will serve it.
        guard !isClosed else {
            socket.close()
            throw .closed
        }

        return IncomingPeer(
            connection: SocketConnection(MessageSocket(socket)),
            verifier: credentials.map(MacPeerVerifier.init))
    }

    /// Stops listening, ending a waiting `next()`, and removes the socket
    /// file. Closing twice does nothing.
    public func close() async {
        let closing = closed.withLock { isClosed in
            guard !isClosed else {
                return false
            }

            isClosed = true
            return true
        }
        guard closing else {
            return
        }

        listener.close()
    }

    // Whether `close()` has been called.
    private var isClosed: Bool {
        closed.withLock { $0 }
    }
}
