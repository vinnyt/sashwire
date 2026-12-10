import Foundation
import Testing

@testable import SashwireCore

@Suite("Client info", .timeLimit(.minutes(1)))
struct ClientInfoTests {
    // SSH_CONNECTION is "<client ip> <client port> <server ip> <server port>".
    @Test(
        "the client address is the first field of SSH_CONNECTION, if it looks like one",
        arguments: [
            ("10.0.0.12 52144 10.0.0.2 22", "10.0.0.12"),
            ("::1 50000 ::1 22", "::1"),
            ("fe80::1%en0 1 2 3", "fe80::1%en0"),
            (nil, nil),
            ("", nil),
            ("\u{1B}[2J 1 2 3", nil),
            (String(repeating: "1", count: 64) + " 1 2 3", String(repeating: "1", count: 64)),
            (String(repeating: "1", count: 65), nil),
        ] as [(String?, String?)]
    )
    func clientFromSSHConnection(connection: String?, client: String?) {
        #expect(ClientInfo(sshConnection: connection).sshClient == client)
    }

    @Test(
        "client info round-trips",
        arguments: [
            ClientInfo(sshClient: "10.0.0.12"),
            ClientInfo(sshClient: nil),
            ClientInfo(sshClient: String(repeating: "1", count: WireLimits.maxStringBytes)),
        ]
    )
    func clientInfoRoundTrips(info: ClientInfo) throws {
        try expectRoundTrip(.clientInfo(info))
    }

    @Test("a client over the UTF-8 byte limit is refused and malformed")
    func oversizeClientRejected() throws {
        let client = String(repeating: "1", count: WireLimits.maxStringBytes + 1)
        let message = Message.clientInfo(ClientInfo(sshClient: client))
        #expect(throws: WireError.malformed(.clientInfo)) { try WireEncoder.encode(message) }
        try expectMalformed(try unvalidatedBytes(message), .clientInfo)
    }

    @Test("an unsupported-request error round-trips")
    func unsupportedRoundTrips() throws {
        let reply = ErrorReply(
            code: .unsupported, message: "This version of Sashwire.app can't do that yet.")
        try expectRoundTrip(.error(reply))
    }
}
