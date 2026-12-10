import SashwireAppCore
import SashwireCore
import Synchronization
import Testing

// The order the peer's facts are gathered in is a security rule: the
// ancestry walk starts from the token's PID, and only the checks that
// follow, by that token, show the walk described the peer.
//
// The client is display only: it comes from the session process's own
// sockets, and when they can't be read the facts still stand.
@Suite("Peer facts gatherer")
struct PeerFactsGathererTests {
    struct WalkFailed: Error {}
    struct CheckFailed: Error {}
    struct RuntimeFailed: Error {}
    struct ReadFailed: Error {}

    // Which closures ran, in order, and with what PID.
    final class Calls: Sendable {
        private let list = Mutex<[String]>([])

        var recorded: [String] {
            list.withLock { $0 }
        }

        func record(_ call: String) {
            list.withLock { $0.append(call) }
        }
    }

    static let mac = IPAddress(ipv4: 10, 0, 0, 2)
    static let laptop = IPAddress(ipv4: 10, 0, 0, 12)

    // The CLI, 4242, run from zsh in an SSH session whose process is 800.
    static let ancestors = [
        PeerAncestor(pid: 900, path: "/bin/zsh", uid: 501),
        PeerAncestor(pid: 800, path: "/usr/libexec/sshd-session", uid: 501),
        PeerAncestor(pid: 700, path: "/usr/libexec/sshd-session", uid: 0),
        PeerAncestor(pid: 1, path: "/sbin/launchd", uid: 0),
    ]

    // The facts of a CLI with `ancestors`, as `facts(…)` gathered them.
    static func gathered(ancestors: [PeerAncestor] = ancestors) -> PeerFacts {
        PeerFacts(
            uid: 501, signature: .satisfiesRequirement, runtime: .hardened, ancestors: ancestors)
    }

    // sshd's end of the session's connection, from the laptop.
    static let fromLaptop = TCPSocket.connected(
        TCPConnection(local: mac, localPort: 22, remote: laptop, remotePort: 52144))

    // A port forwarded from the session to this Mac's screen sharing.
    static let forward = TCPSocket.connected(
        TCPConnection(local: mac, localPort: 61000, remote: mac, remotePort: 5900))

    // `facts` with the client these reads give, recording each read.
    private static func addingClient(
        _ calls: Calls,
        to facts: PeerFacts = gathered(),
        sockets: @escaping () throws -> [TCPSocket] = { [forward, fromLaptop] },
        ownAddresses: @escaping () throws -> [IPAddress] = { [mac] }
    ) -> PeerFacts {
        PeerFactsGatherer.addingClient(
            to: facts,
            reads: ClientReads(
                sockets: { pid in
                    calls.record("sockets \(pid)")
                    return try sockets()
                },
                ownAddresses: {
                    calls.record("own addresses")
                    return try ownAddresses()
                }))
    }

    @Test("the ancestry is walked from the peer's PID first, then the signature and runtime")
    func walksThenChecks() throws {
        let calls = Calls()

        let facts = try PeerFactsGatherer.facts(
            uid: 501, pid: 4242,
            ancestors: { pid in
                calls.record("ancestors \(pid)")
                return Self.ancestors
            },
            signature: {
                calls.record("signature")
                return .satisfiesRequirement
            },
            runtime: {
                calls.record("runtime")
                return .notHardened
            })

        #expect(calls.recorded == ["ancestors 4242", "signature", "runtime"])
        let expected = PeerFacts(
            uid: 501, signature: .satisfiesRequirement, runtime: .notHardened,
            ancestors: Self.ancestors)
        #expect(facts == expected)
    }

    @Test("a signature check that fails after the walk succeeded throws")
    func checkFailureThrows() {
        let calls = Calls()

        #expect(throws: CheckFailed.self) {
            try PeerFactsGatherer.facts(
                uid: 501, pid: 4242,
                ancestors: { _ in
                    calls.record("ancestors")
                    return Self.ancestors
                },
                signature: { throw CheckFailed() },
                runtime: {
                    calls.record("runtime")
                    return .hardened
                })
        }
        #expect(calls.recorded == ["ancestors"])
    }

    @Test("a runtime read that fails after the signature check throws")
    func runtimeFailureThrows() {
        let calls = Calls()

        #expect(throws: RuntimeFailed.self) {
            try PeerFactsGatherer.facts(
                uid: 501, pid: 4242,
                ancestors: { _ in
                    calls.record("ancestors")
                    return Self.ancestors
                },
                signature: {
                    calls.record("signature")
                    return .satisfiesRequirement
                },
                runtime: { throw RuntimeFailed() })
        }
        #expect(calls.recorded == ["ancestors", "signature"])
    }

    @Test("a walk that fails throws, and the signature and runtime are never checked")
    func walkFailureSkipsCheck() {
        let calls = Calls()

        #expect(throws: WalkFailed.self) {
            try PeerFactsGatherer.facts(
                uid: 501, pid: 4242,
                ancestors: { _ in throw WalkFailed() },
                signature: {
                    calls.record("signature")
                    return .satisfiesRequirement
                },
                runtime: {
                    calls.record("runtime")
                    return .hardened
                })
        }
        #expect(calls.recorded.isEmpty)
    }

    // MARK: - The client

    @Test("the client comes from the session process's sockets, and the facts stand")
    func clientFromSession() {
        let calls = Calls()

        let facts = Self.addingClient(calls)

        #expect(calls.recorded == ["sockets 800", "own addresses"])
        #expect(facts.client?.address == Self.laptop)
        #expect(facts.client?.isViaThisMac == false)
        #expect(
            PeerFacts(
                uid: facts.uid, signature: facts.signature, runtime: facts.runtime,
                ancestors: facts.ancestors) == Self.gathered())
    }

    @Test("a session from one of this Mac's addresses came via this Mac")
    func clientOnThisMac() {
        let fromMac = TCPSocket.connected(
            TCPConnection(local: Self.mac, localPort: 22, remote: Self.mac, remotePort: 52144))

        let facts = Self.addingClient(Calls(), sockets: { [fromMac] })

        #expect(facts.client?.address == Self.mac)
        #expect(facts.client?.isViaThisMac == true)
    }

    @Test("without a session process, no socket is read and the client is unknown")
    func noSessionProcess() {
        let calls = Calls()
        let ancestors = [
            PeerAncestor(pid: 900, path: "/bin/zsh", uid: 501),
            PeerAncestor(pid: 700, path: "/usr/libexec/sshd-session", uid: 0),
        ]

        let facts = Self.addingClient(calls, to: Self.gathered(ancestors: ancestors))

        #expect(calls.recorded.isEmpty)
        #expect(facts == Self.gathered(ancestors: ancestors))
    }

    @Test("sockets that can't be read leave the client unknown, and the facts stand")
    func socketsUnreadable() {
        let facts = Self.addingClient(Calls(), sockets: { throw ReadFailed() })

        #expect(facts == Self.gathered())
    }

    @Test("this Mac's addresses that can't be read leave the client unknown")
    func ownAddressesUnreadable() {
        let facts = Self.addingClient(Calls(), ownAddresses: { throw ReadFailed() })

        #expect(facts == Self.gathered())
    }

    @Test("a session process without the SSH connection leaves the client unknown")
    func noSSHConnection() {
        let facts = Self.addingClient(Calls(), sockets: { [Self.forward] })

        #expect(facts == Self.gathered())
    }
}
