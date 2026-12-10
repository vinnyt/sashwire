/// A TCP connection a process holds, as the kernel reports it: its
/// address and port at each end. No two connections share all four.
public struct TCPConnection: Hashable, Sendable {
    /// This end's address.
    public let local: IPAddress

    /// This end's port.
    public let localPort: UInt16

    /// The other end's address.
    public let remote: IPAddress

    /// The other end's port.
    public let remotePort: UInt16

    /// The connection from `local`:`localPort` to `remote`:`remotePort`.
    public init(local: IPAddress, localPort: UInt16, remote: IPAddress, remotePort: UInt16) {
        self.local = local
        self.localPort = localPort
        self.remote = remote
        self.remotePort = remotePort
    }
}

/// A TCP socket a process holds, as the kernel reports it.
public enum TCPSocket: Hashable, Sendable {
    /// A connection, accepted or made.
    case connected(TCPConnection)

    /// Bound to `local`:`port` with no other end, such as a listener.
    case unconnected(local: IPAddress, port: UInt16)
}

/// Where an SSH session connects from, read from the SSH server's own
/// connection, never from anything the CLI or its user can set.
///
/// The session process (`PeerPolicy.sessionProcess(of:among:)`) holds the
/// connection sshd accepted, and it may also hold sockets for forwarded
/// ports. Only the first is on port 22: for Remote Login launchd listens
/// on `*:22` as root, so no user can listen there too, and a connection
/// on that port can only come through the SSH server.
///
/// That holds only while launchd has port 22. macOS lets any user listen
/// on a low port of the wildcard address, so with Remote Login moved to
/// another port, a session could forward `*:22` to itself
/// (`ssh -R '*:22:…'`, where `GatewayPorts` allows it) and accept a
/// connection from an address of the user's choosing. So while the
/// session process holds a socket on port 22 with no other end, its
/// client isn't verified. One that accepted such a connection and then
/// cancelled the forward is not caught.
public struct SessionClient: Hashable, Sendable {
    /// The port Remote Login's SSH server listens on.
    public static let sshPort: UInt16 = 22

    /// The address the session's connection comes from: the last hop,
    /// such as a jump host.
    public let address: IPAddress

    /// Whether `address` is this Mac's own, loopback or another: the
    /// session came via this Mac. Any SSH user can arrange that, with
    /// `ssh -J owner@mac owner@localhost` or a forward to port 22 such as
    /// `ssh -L 2222:localhost:22`, so it says nothing about who is at the
    /// Mac.
    public let isViaThisMac: Bool

    /// The client of the session whose process holds `sockets`, on a Mac
    /// with addresses `ownAddresses`. Nil unless exactly one of `sockets`
    /// is a connection on `sshPort` and none is unconnected on it.
    public init?(sockets: [TCPSocket], ownAddresses: [IPAddress]) {
        guard !sockets.contains(where: Self.isOnSSHPortUnconnected) else {
            return nil
        }

        let onSSHPort = Set(sockets.compactMap(Self.sshConnection))
        guard onSSHPort.count == 1, let session = onSSHPort.first else {
            return nil
        }

        let address = session.remote
        self.init(
            address: address,
            isViaThisMac: address.isLoopback || ownAddresses.contains(address))
    }

    // `socket`, if it is a connection on the SSH port.
    private static func sshConnection(_ socket: TCPSocket) -> TCPConnection? {
        guard case .connected(let connection) = socket, connection.localPort == sshPort else {
            return nil
        }

        return connection
    }

    // Whether `socket` is on the SSH port with no other end, such as a
    // listener.
    private static func isOnSSHPortUnconnected(_ socket: TCPSocket) -> Bool {
        guard case .unconnected(_, let port) = socket else {
            return false
        }

        return port == sshPort
    }

    // Internal, so only a session's connections make one outside this
    // module (tests reach it with @testable).
    init(address: IPAddress, isViaThisMac: Bool) {
        self.address = address
        self.isViaThisMac = isViaThisMac
    }
}
