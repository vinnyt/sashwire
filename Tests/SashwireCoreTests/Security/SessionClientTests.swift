import Testing

@testable import SashwireCore

@Suite("Session client")
struct SessionClientTests {
    private static let mac = IPAddress(ipv4: 10, 0, 0, 2)
    private static let laptop = IPAddress(ipv4: 10, 0, 0, 12)
    private static let loopback = IPAddress(ipv4: 127, 0, 0, 1)

    // fe80::1, on lo0 (zone 1) or on the network (zone 14).
    private static let linkLocal: [UInt8] = [0xFE, 0x80] + [UInt8](repeating: 0, count: 13) + [1]

    // The SSH server's end of a connection from `client`.
    private static func sshConnection(from client: IPAddress, port: UInt16 = 52144)
        -> TCPSocket
    {
        .connected(TCPConnection(local: mac, localPort: 22, remote: client, remotePort: port))
    }

    // A forward's connection.
    private static func forward(
        _ local: IPAddress, _ localPort: UInt16, to remote: IPAddress, _ remotePort: UInt16
    ) -> TCPSocket {
        .connected(
            TCPConnection(
                local: local, localPort: localPort, remote: remote, remotePort: remotePort))
    }

    @Test("the client is the other end of the one connection on the SSH port")
    func clientOfSSHConnection() throws {
        let client = try #require(
            SessionClient(sockets: [Self.sshConnection(from: Self.laptop)], ownAddresses: []))

        #expect(client.address == Self.laptop)
        #expect(!client.isViaThisMac)
    }

    // An SSH server process may hold its connection twice, as its input
    // and its output.
    @Test("the same connection held twice is one connection")
    func duplicateDescriptors() {
        let held = Self.sshConnection(from: Self.laptop)

        let client = SessionClient(sockets: [held, held], ownAddresses: [])

        #expect(client?.address == Self.laptop)
    }

    // Forwarded ports (-L, -R, -D) and X11 make connections of their own
    // in the session process. None is on port 22: only the SSH server's
    // listener accepts there, and no user may bind it.
    @Test("forwarded connections, to or from anywhere, are never the client")
    func forwardsIgnored() {
        let forwards = [
            Self.forward(Self.mac, 61000, to: Self.loopback, 22),
            Self.forward(Self.loopback, 8080, to: Self.loopback, 50001),
            .unconnected(local: Self.loopback, port: 8080),
            Self.forward(Self.mac, 61001, to: Self.mac, 5900),
        ]

        let client = SessionClient(
            sockets: forwards + [Self.sshConnection(from: Self.laptop)] + forwards,
            ownAddresses: [Self.mac])

        #expect(client?.address == Self.laptop)
    }

    @Test("no connection on the SSH port gives no client")
    func noSSHConnection() {
        let forward = Self.forward(Self.mac, 61000, to: Self.laptop, 22)

        #expect(SessionClient(sockets: [forward], ownAddresses: []) == nil)
        #expect(SessionClient(sockets: [], ownAddresses: []) == nil)
    }

    @Test("two connections on the SSH port give no client: which is the session's isn't known")
    func ambiguous() {
        let sockets = [
            Self.sshConnection(from: Self.laptop),
            Self.sshConnection(from: Self.loopback),
        ]

        #expect(SessionClient(sockets: sockets, ownAddresses: []) == nil)
    }

    // macOS lets any user listen on port 22 of the wildcard address once
    // launchd doesn't, as when Remote Login is moved to another port.
    // Then `ssh -R '*:22:…'` has the session process listen there and
    // accept a connection from wherever the user likes.
    @Test(
        "a session process listening on the SSH port gives no client: its connection there may be its own",
        arguments: [IPAddress(ipv4: 0, 0, 0, 0), IPAddress(ipv4: 10, 0, 0, 2)])
    func listeningOnSSHPort(local: IPAddress) {
        let sockets = [Self.sshConnection(from: Self.laptop), .unconnected(local: local, port: 22)]

        #expect(SessionClient(sockets: sockets, ownAddresses: []) == nil)
    }

    @Test(
        "a client on a loopback address came via this Mac",
        arguments: [[127, 0, 0, 1], [127, 1, 2, 3], [UInt8](repeating: 0, count: 15) + [1]]
    )
    func loopbackIsViaThisMac(bytes: [UInt8]) throws {
        let client = try #require(IPAddress(bytes: bytes))

        let found = SessionClient(
            sockets: [Self.sshConnection(from: client)], ownAddresses: [Self.mac])

        #expect(found?.isViaThisMac == true)
    }

    // `ssh 10.0.0.2` from the Mac itself, or bound to another of its
    // addresses with `ssh -b`.
    @Test("a client on one of this Mac's own addresses came via this Mac")
    func ownAddressIsViaThisMac() {
        let vpn = IPAddress(ipv4: 100, 64, 0, 7)

        let found = SessionClient(
            sockets: [Self.sshConnection(from: vpn)], ownAddresses: [Self.mac, vpn])

        #expect(found?.isViaThisMac == true)
    }

    @Test("a link-local client came via this Mac only in the zone the Mac has it in")
    func linkLocalZone() throws {
        let onLoopback = try #require(IPAddress(bytes: Self.linkLocal, zone: 1))
        let onNetwork = try #require(IPAddress(bytes: Self.linkLocal, zone: 14))

        let local = SessionClient(
            sockets: [Self.sshConnection(from: onLoopback)], ownAddresses: [onLoopback])
        let remote = SessionClient(
            sockets: [Self.sshConnection(from: onNetwork)], ownAddresses: [onLoopback])

        #expect(local?.isViaThisMac == true)
        #expect(remote?.isViaThisMac == false)
    }

    @Test("the SSH port is 22, the port launchd listens on for Remote Login")
    func sshPort() {
        #expect(SessionClient.sshPort == 22)
    }
}
