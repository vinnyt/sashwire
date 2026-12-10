import Dispatch
import SashwireAppCore
import SashwireCodeSign
import SashwireCore
import SashwirePOSIX

/// Gathers a connecting CLI's facts from the kernel and Security, in the
/// order `PeerFactsGatherer` sets.
public struct MacPeerVerifier: PeerVerifier {
    private let credentials: PeerCredentials

    /// A verifier of the peer `credentials` describe, read at once after
    /// accepting it.
    public init(credentials: PeerCredentials) {
        self.credentials = credentials
    }

    /// The peer's user, its ancestors by executable path and real user ID
    /// (never by name), and its signature against `CodeRequirements.cli`
    /// and its runtime, both read by its audit token. Runs on
    /// `PeerCheckQueue`. Throws when any of them can't be read, as when the
    /// peer has exited (`CodeSignError.processGone`); the session then
    /// refuses the peer. Then where its SSH session connects from, from
    /// the session process's sockets and this Mac's addresses; when those
    /// can't be read the client is nil, and the peer isn't refused for it.
    public func facts() async throws -> PeerFacts {
        let credentials = credentials
        return try await PeerCheckQueue.run {
            // The walk's processes, so the session process's sockets are
            // read only while its PID still names the process walked.
            var walked: [ProcessEntry] = []
            let facts = try PeerFactsGatherer.facts(
                uid: credentials.uid,
                pid: credentials.pid,
                ancestors: { pid in
                    walked = try ProcessAncestry.ancestors(of: pid)
                    return walked.map { entry in
                        PeerAncestor(pid: entry.pid, path: entry.path, uid: entry.uid)
                    }
                },
                signature: {
                    try CodeSignature.check(
                        auditToken: credentials.auditToken.bytes,
                        requirement: CodeRequirements.cli)
                },
                runtime: {
                    try CodeSignature.runtime(auditToken: credentials.auditToken.bytes)
                })
            return PeerFactsGatherer.addingClient(
                to: facts,
                reads: ClientReads(
                    sockets: { pid in try ProcessSockets.tcpSockets(of: pid, among: walked) },
                    ownAddresses: { try InterfaceAddresses.current() }))
        }
    }
}

// The serial queue the blocking peer checks run on: process-table walks
// (sysctl) and Security's signature checks, which would otherwise hold a
// thread of Swift's cooperative pool while they work.
enum PeerCheckQueue {
    private static let queue = DispatchQueue(label: "org.vinnyt.sashwire.peer-checks")

    // `work`'s result, or its error, run on the queue.
    static func run<Value: Sendable>(
        _ work: @escaping @Sendable () throws -> Value
    ) async throws -> Value {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                continuation.resume(with: Result { try work() })
            }
        }
    }
}
