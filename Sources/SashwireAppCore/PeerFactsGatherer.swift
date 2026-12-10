import SashwireCore

/// Gathers a connecting process's facts in the one order that ties them
/// to the same process.
///
/// A PID can come to name another process; an audit token can't. So the
/// ancestry walk starts from the PID in the peer's audit token, and only
/// then are the signature and the runtime read by that token: a token
/// whose PID was reused during the walk names no running process any more,
/// so the reads fail rather than vouch for a walk of another process
/// (`ProcessAncestry` documents this).
///
/// Then, once those facts stand, the client (`addingClient(to:reads:)`):
/// read from the sockets the SSH session's own process holds
/// (`PeerPolicy.sessionProcess(of:among:)`, `SessionClient`), never from
/// the CLI. It is display only, so failing to read it never refuses the
/// peer: the client is then unknown, and the menu says it isn't verified.
public enum PeerFactsGatherer {
    /// The facts of the peer running as `uid` whose audit token names
    /// `pid`: first `ancestors(pid)`, then `signature()`, then `runtime()`.
    /// Throws what any of them throws; none runs after one that throws.
    public static func facts(
        uid: UInt32,
        pid: Int32,
        ancestors: (Int32) throws -> [PeerAncestor],
        signature: () throws -> PeerSignature,
        runtime: () throws -> PeerRuntime
    ) throws -> PeerFacts {
        let walked = try ancestors(pid)
        let checked = try signature()
        let hardening = try runtime()
        return PeerFacts(uid: uid, signature: checked, runtime: hardening, ancestors: walked)
    }

    /// `facts`, with the client of the SSH session they were gathered in,
    /// read through `reads` from the session process among their
    /// ancestors. The other facts are kept as they are. The client is nil
    /// when there is no session process or a read throws.
    public static func addingClient(to facts: PeerFacts, reads: ClientReads) -> PeerFacts {
        PeerFacts(
            uid: facts.uid, signature: facts.signature, runtime: facts.runtime,
            ancestors: facts.ancestors,
            client: sessionClient(of: facts.uid, among: facts.ancestors, reads: reads))
    }

    // The client of the session `walked` runs in, or nil when there is no
    // session process or its sockets can't be read: display only, so a
    // read error means "not verified", not a refusal.
    private static func sessionClient(
        of uid: UInt32, among walked: [PeerAncestor], reads: ClientReads
    ) -> SessionClient? {
        guard let session = PeerPolicy.sessionProcess(of: uid, among: walked),
            let held = try? reads.sockets(session.pid),
            let own = try? reads.ownAddresses()
        else {
            return nil
        }

        return SessionClient(sockets: held, ownAddresses: own)
    }
}

/// How `PeerFactsGatherer` reads where an SSH session connects from.
public struct ClientReads {
    /// The TCP sockets process `pid`, found by the walk, holds, every
    /// one of them. Must throw if `pid` names another process by the time
    /// they are read.
    public let sockets: (Int32) throws -> [TCPSocket]

    /// This Mac's own addresses.
    public let ownAddresses: () throws -> [IPAddress]

    /// Reads through `sockets` and `ownAddresses`.
    public init(
        sockets: @escaping (Int32) throws -> [TCPSocket],
        ownAddresses: @escaping () throws -> [IPAddress]
    ) {
        self.sockets = sockets
        self.ownAddresses = ownAddresses
    }
}
