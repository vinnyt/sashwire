import Foundation
import SashwireCore
import Testing

@testable import SashwirePOSIX

@Suite("Interface addresses", .timeLimit(.minutes(1)))
struct InterfaceAddressesTests {
    @Test("this Mac's addresses include its loopback addresses")
    func includesLoopback() throws {
        let ipv6Loopback = try #require(IPAddress(bytes: [UInt8](repeating: 0, count: 15) + [1]))

        let own = try InterfaceAddresses.current()

        #expect(own.contains(IPAddress(ipv4: 127, 0, 0, 1)))
        #expect(own.contains(ipv6Loopback))
    }

    // lo0 always has fe80::1. The kernel reports a connection's address
    // with its zone embedded, getifaddrs with sin6_scope_id; both must
    // give the same address, or this Mac wouldn't know itself.
    @Test("a link-local connection to this Mac comes from one of its own addresses")
    func linkLocalConnectionIsOwn() throws {
        let lo0 = if_nametoindex("lo0")
        let linkLocal = try #require(
            IPAddress(bytes: [0xFE, 0x80] + [UInt8](repeating: 0, count: 13) + [1], zone: lo0))
        let connection = try LoopbackConnection(to: "fe80::1", zone: lo0)
        defer { connection.close() }
        let accepted = TCPSocket.connected(
            TCPConnection(
                local: linkLocal, localPort: connection.port, remote: linkLocal,
                remotePort: try connection.clientPort()))

        let held = try ProcessSockets.tcpSockets(of: getpid())

        #expect(held.contains(accepted))
        #expect(try InterfaceAddresses.current().contains(linkLocal))
    }
}
