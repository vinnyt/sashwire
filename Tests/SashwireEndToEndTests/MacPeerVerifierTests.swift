import Foundation
import SashwireCore
import SashwireMac
import SashwireTestSupport
import Testing

// The production verifier against a real peer: nc, an ad hoc copy signed
// as each test says, connected to a socket of this test's.
@Suite("Mac peer verifier", .timeLimit(.minutes(1)))
struct MacPeerVerifierTests {
    @Test(
        "the facts hold the runtime the peer runs with",
        arguments: [
            (NetcatSigning.runtime, PeerRuntime.hardened),
            (.plain, .notHardened),
            (.debuggable, .notHardened),
        ]
    )
    func readsRuntime(signing: NetcatSigning, runtime: PeerRuntime) async throws {
        let facts = try await NetcatPeer.run(signing) { peer in
            try await MacPeerVerifier(credentials: peer).facts()
        }

        #expect(facts.runtime == runtime)
    }

    @Test("the facts hold the peer's user, its signature against the CLI's, and its ancestors")
    func readsUserSignatureAndAncestors() async throws {
        let facts = try await NetcatPeer.run(.runtime) { peer in
            try await MacPeerVerifier(credentials: peer).facts()
        }

        #expect(facts.uid == getuid())
        #expect(
            facts.signature
                == .failsRequirement(teamID: nil, identifier: NetcatPeer.copyIdentifier))
        // nc's parent is this test's process; every chain ends at launchd.
        #expect(facts.ancestors.first?.uid == getuid())
        #expect(facts.ancestors.last == PeerAncestor(pid: 1, path: "/sbin/launchd", uid: 0))
    }

    // No SSH server is above this test, so there is no session process
    // whose sockets name a client.
    @Test("a peer outside SSH has no client, and its facts stand")
    func noClientOutsideSSH() async throws {
        let facts = try await NetcatPeer.run(.runtime) { peer in
            try await MacPeerVerifier(credentials: peer).facts()
        }

        #expect(facts.client == nil)
        #expect(facts.runtime == .hardened)
    }
}
