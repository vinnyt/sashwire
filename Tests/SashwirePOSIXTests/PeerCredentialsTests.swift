import Foundation
import Testing

@testable import SashwirePOSIX

@Suite("Peer credentials", .timeLimit(.minutes(1)))
struct PeerCredentialsTests {
    // The size of the kernel's `audit_token_t`.
    private static let auditTokenBytes = 32

    @Test("both ends of a pair made by this process see this process as the peer")
    func peerCredentialsAreOurs() throws {
        let (first, second) = try UnixSocket.pair()

        for socket in [first, second] {
            let credentials = try socket.peerCredentials()
            #expect(credentials.uid == getuid())
            #expect(credentials.pid == getpid())
            #expect(credentials.auditToken.bytes.count == Self.auditTokenBytes)
        }
    }

    @Test("reading the peer of a closed socket throws EBADF")
    func peerCredentialsAfterCloseThrowsEBADF() throws {
        let (first, second) = try UnixSocket.pair()
        first.close()

        #expect(throws: SystemError(call: "getpeereid", code: EBADF)) {
            try first.peerCredentials()
        }
        withExtendedLifetime(second) {}
    }

    @Test("a token whose effective user isn't the peer's user throws")
    func tokenOfAnotherUserThrows() {
        let token = auditToken(effectiveUID: getuid() + 1, pid: 42)

        #expect(throws: SystemError(call: PeerCredentials.mismatchCall, code: EAUTH)) {
            try PeerCredentials(uid: getuid(), token: token)
        }
    }

    @Test("the PID comes from the audit token")
    func pidComesFromToken() throws {
        let token = auditToken(effectiveUID: getuid(), pid: 42)

        let credentials = try PeerCredentials(uid: getuid(), token: token)

        #expect(credentials.pid == 42)
        #expect(credentials.auditToken.bytes.count == Self.auditTokenBytes)
    }
}

// A token holding `effectiveUID` and `pid` in the slots libbsm reads them
// from (val[1] and val[5]), and zero elsewhere.
private func auditToken(effectiveUID: UInt32, pid: Int32) -> audit_token_t {
    audit_token_t(val: (0, effectiveUID, 0, 0, 0, UInt32(bitPattern: pid), 0, 0))
}
