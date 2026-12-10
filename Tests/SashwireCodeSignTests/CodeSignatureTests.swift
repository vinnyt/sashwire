import Foundation
import SashwireCore
import SashwirePOSIX
import SashwireTestSupport
import Security
import Testing

@testable import SashwireCodeSign

// Most tests check this process, which is SwiftPM's test host
// (swiftpm-testing-helper), not the test bundle. Its signature comes with
// the toolchain: ad hoc under Xcode, signed with Apple's team under the
// Command Line Tools. So the tests read its identity instead of assuming
// one. The nc tests check another process, signed by Apple.
@Suite("Code signatures", .timeLimit(.minutes(1)))
struct CodeSignatureTests {
    // The index of the audit token's pidversion word, which changes each
    // time the PID is given to a new program.
    private static let pidVersionWord = 7

    // The size of one audit token word.
    private static let wordBytes = 4

    // A program signed by Apple, run as a peer process: `nc -U <path>`
    // connects to the Unix socket at `path`.
    private static let netcatPath = "/usr/bin/nc"

    // nc's signing identifier, as `codesign -dv /usr/bin/nc` shows it.
    private static let netcatIdentifier = "com.apple.nc"

    // The longest wait for nc to connect. Only a failing test reaches it.
    private static let connectLimit: Duration = .seconds(10)

    // The pause between tries to connect to nc while it starts listening.
    private static let connectInterval: Duration = .milliseconds(10)

    // The CLI requirement's last clauses, from its first "!(": the
    // entitlements it refuses. Ad hoc copies of nc fail its other clauses,
    // so the tests check these alone. Nil when there are none.
    private static let cliRefusals = CodeRequirements.cli.range(of: "!(").map { start in
        String(CodeRequirements.cli[start.lowerBound...])
    }

    @Test("this process's identity names it, never with Sashwire's team")
    func ownIdentityIsNotSashwires() throws {
        let identity = try CodeSignature.identity(auditToken: ownAuditToken())

        #expect(identity.identifier?.isEmpty == false)
        #expect(identity.teamID?.isEmpty != true)
        #expect(identity.teamID != CodeRequirements.teamID)
    }

    @Test(
        "this process fails Sashwire's requirements and reports its own identity",
        arguments: [CodeRequirements.cli, CodeRequirements.app]
    )
    func ownProcessFailsCLIRequirement(requirement: String) throws {
        let token = try ownAuditToken()
        let identity = try CodeSignature.identity(auditToken: token)

        let signature = try CodeSignature.check(auditToken: token, requirement: requirement)

        #expect(
            signature
                == .failsRequirement(teamID: identity.teamID, identifier: identity.identifier)
        )
    }

    @Test("this process satisfies a requirement naming its own identifier")
    func ownProcessSatisfiesOwnIdentifier() throws {
        let token = try ownAuditToken()
        let identifier = try #require(CodeSignature.identity(auditToken: token).identifier)

        let signature = try CodeSignature.check(
            auditToken: token,
            requirement: "identifier \"\(identifier)\""
        )

        #expect(signature == .satisfiesRequirement)
    }

    @Test("the identity of another process is that process's own")
    func peerIdentityIsThePeers() async throws {
        let identity = try await NetcatPeer.run(.apple) { peer in
            try CodeSignature.identity(auditToken: peer.auditToken.bytes)
        }

        #expect(identity.identifier == Self.netcatIdentifier)
    }

    @Test("a client sees the listening process: its PID and its signing identity")
    func clientSeesListenerProcess() async throws {
        let directory = try makeSocketDirectory()
        defer { removeDirectory(directory) }
        let path = directory.appending(path: "nc.sock").path(percentEncoded: false)

        let netcat = Process()
        netcat.executableURL = URL(filePath: Self.netcatPath)
        netcat.arguments = ["-lU", path]
        // nc reads this pipe, which stays open, so nc runs until ended.
        netcat.standardInput = Pipe()
        netcat.standardOutput = FileHandle.nullDevice
        netcat.standardError = FileHandle.nullDevice
        try netcat.run()
        defer {
            netcat.terminate()
            netcat.waitUntilExit()
        }

        let connection = try await connectWhenListening(to: path)
        defer { connection.close() }
        // Read at once after connecting, before any other await.
        let credentials = try connection.peerCredentials()
        let identity = try CodeSignature.identity(auditToken: credentials.auditToken.bytes)

        #expect(credentials.pid == netcat.processIdentifier)
        #expect(credentials.uid == getuid())
        #expect(identity.identifier == Self.netcatIdentifier)
    }

    @Test("another process signed by Apple satisfies \"anchor apple\"")
    func appleSignedPeerSatisfiesAnchorApple() async throws {
        let signature = try await NetcatPeer.run(.apple) { peer in
            try CodeSignature.check(auditToken: peer.auditToken.bytes, requirement: "anchor apple")
        }

        #expect(signature == .satisfiesRequirement)
    }

    @Test("a token from an earlier program with the same PID means the process is gone")
    func stalePidVersionIsProcessGone() throws {
        let token = try stale(ownAuditToken())

        #expect(throws: CodeSignError.processGone) {
            try CodeSignature.check(auditToken: token, requirement: CodeRequirements.cli)
        }
    }

    @Test("reading the identity of a gone process throws")
    func identityOfGoneProcessThrows() throws {
        let token = try stale(ownAuditToken())

        #expect(throws: CodeSignError.processGone) {
            try CodeSignature.identity(auditToken: token)
        }
    }

    @Test("a token that isn't 32 bytes means the process is gone", arguments: [0, 31, 33])
    func wrongSizeTokenIsProcessGone(byteCount: Int) {
        #expect(throws: CodeSignError.processGone) {
            try CodeSignature.check(
                auditToken: Data(count: byteCount),
                requirement: CodeRequirements.cli
            )
        }
    }

    // Apple's own nc: its file has no runtime flag, but macOS runs it with
    // the hardened runtime, so only a read of the running process says
    // hardened. The copies are the same program signed ad hoc, so only the
    // runtime flag and `get-task-allow` differ.
    @Test(
        "a peer's runtime is the one it runs with, and get-task-allow undoes it",
        arguments: [
            (NetcatSigning.apple, PeerRuntime.hardened),
            (.runtime, .hardened),
            (.plain, .notHardened),
            (.debuggable, .notHardened),
        ]
    )
    func peerRuntimeIsTheKernels(signing: NetcatSigning, runtime: PeerRuntime) async throws {
        let read = try await NetcatPeer.run(signing) { peer in
            try CodeSignature.runtime(auditToken: peer.auditToken.bytes)
        }

        #expect(read == runtime)
    }

    @Test("a peer with no entitlements passes the CLI requirement's refusals")
    func plainPeerPassesRefusals() async throws {
        let refusals = try #require(Self.cliRefusals)

        let signature = try await NetcatPeer.run(.runtime) { peer in
            try CodeSignature.check(auditToken: peer.auditToken.bytes, requirement: refusals)
        }

        #expect(signature == .satisfiesRequirement)
    }

    @Test(
        "a peer with an entitlement that lets code in fails the CLI requirement's refusals",
        arguments: [NetcatSigning.debuggable, .libraryValidationOff, .dyldVariables]
    )
    func entitledPeerFailsRefusals(signing: NetcatSigning) async throws {
        let refusals = try #require(Self.cliRefusals)

        let signature = try await NetcatPeer.run(signing) { peer in
            try CodeSignature.check(auditToken: peer.auditToken.bytes, requirement: refusals)
        }

        #expect(
            signature == .failsRequirement(teamID: nil, identifier: NetcatPeer.copyIdentifier))
    }

    @Test("reading the runtime of a gone process throws")
    func runtimeOfGoneProcessThrows() throws {
        let token = try stale(ownAuditToken())

        #expect(throws: CodeSignError.processGone) {
            try CodeSignature.runtime(auditToken: token)
        }
    }

    @Test("a requirement that doesn't parse throws")
    func badRequirementThrows() throws {
        let token = try ownAuditToken()

        #expect(throws: CodeSignError.badRequirement) {
            try CodeSignature.check(auditToken: token, requirement: "not a requirement ((")
        }
    }

    // A connection to the listener at `path`, once one listens there. While
    // nothing does, tries again every `connectInterval`, for about
    // `connectLimit`: a limit only a failing test reaches, whose last try
    // throws why.
    private func connectWhenListening(to path: String) async throws -> UnixSocket {
        let tries = Int(Self.connectLimit / Self.connectInterval)
        for _ in 0..<tries {
            do throws(ConnectError) {
                return try UnixSocket.connect(to: path)
            } catch .notListening {
                try await Task.sleep(for: Self.connectInterval)
            }
        }
        return try UnixSocket.connect(to: path)
    }

    // A new directory of this test's own under $TMPDIR, named cs-<8 hex
    // digits> so a socket path in it stays under the 103-byte limit.
    private func makeSocketDirectory() throws -> URL {
        let name = "cs-\(UUID().uuidString.prefix(8))"
        let directory = FileManager.default.temporaryDirectory.appending(path: name)
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700]
        )
        return directory
    }

    // Removes `directory` and everything in it.
    private func removeDirectory(_ directory: URL) {
        do {
            try FileManager.default.removeItem(at: directory)
        } catch {
            Issue.record(error, "couldn't remove \(directory.path(percentEncoded: false))")
        }
    }

    // This process's audit token, read as the peer of a socket pair it made.
    private func ownAuditToken() throws -> Data {
        let (first, second) = try UnixSocket.pair()
        defer {
            first.close()
            second.close()
        }
        return try first.peerCredentials().auditToken.bytes
    }

    // `token` with its pidversion word increased by one: the token of the
    // program that had this PID before or will have it next. Words are in
    // the Mac's native byte order, little-endian.
    private func stale(_ token: Data) throws -> Data {
        let start = token.startIndex + Self.pidVersionWord * Self.wordBytes
        let range = start..<(start + Self.wordBytes)
        try #require(token.indices.contains(range.upperBound - 1))

        let pidVersion = token[range].reversed().reduce(UInt32(0)) { word, byte in
            word << 8 | UInt32(byte)
        }
        let next = pidVersion &+ 1
        let nextBytes = (0..<Self.wordBytes).map { index in
            UInt8(truncatingIfNeeded: next >> (8 * index))
        }

        var result = token
        result.replaceSubrange(range, with: nextBytes)
        return result
    }
}
