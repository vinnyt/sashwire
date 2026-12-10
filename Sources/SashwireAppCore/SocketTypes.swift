import SashwireCore

/// Why a `Listener` gave no connection.
public enum ListenerError: Error, Equatable, Sendable {
    /// The listener is closed: it gives no more connections.
    case closed

    /// This accept failed, as when the process is out of descriptors
    /// (`EMFILE`, `ENFILE`) or one connection broke; a later one may
    /// succeed.
    case transient
}

/// A CLI that connected to Sashwire's socket.
public struct IncomingPeer: Sendable {
    /// The CLI's connection.
    public let connection: any Connection

    /// Gathers the CLI's facts; nil when its credentials couldn't be read.
    public let verifier: (any PeerVerifier)?

    /// A CLI on `connection`, whose facts `verifier` gathers.
    public init(connection: any Connection, verifier: (any PeerVerifier)?) {
        self.connection = connection
        self.verifier = verifier
    }
}

/// Why Sashwire's socket couldn't be claimed.
public enum SocketBindError: Error, Equatable, Sendable {
    /// A program accepts connections on the socket. Its facts, or nil when
    /// they couldn't be read.
    case liveListener(ServerFacts?)

    /// Another program bound the socket's path while this one was setting
    /// it up (`EADDRINUSE`), as when two copies of Sashwire.app start at
    /// once. Binding again finds the winner listening.
    case pathTaken

    /// The socket couldn't be set up for another reason.
    case setupFailed
}
