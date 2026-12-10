// Decides whether the CLI talks to the process listening on Sashwire's
// socket. The OS adapters gather the facts; this file only judges them.

import Foundation

/// What the OS adapters learned about the socket's listener.
public struct ServerFacts: Equatable, Sendable {
    /// The listener's user ID.
    public let uid: UInt32

    /// The listener's signature, checked against `CodeRequirements.app`.
    public let signature: PeerSignature

    /// Facts about a listener.
    public init(uid: UInt32, signature: PeerSignature) {
        self.uid = uid
        self.signature = signature
    }
}

/// What the system said, when asked, about the process at the server's
/// end of a connection. macOS names the process that last used that end,
/// so readings taken at two moments may name two processes.
public struct ServerReading: Equatable, Sendable {
    /// That process's audit token, byte for byte: the kernel's name for
    /// it, which no other process has. It changes when the process calls
    /// `exec`.
    public let auditToken: Data

    /// That process's user and signature.
    public let facts: ServerFacts

    /// A reading of the process `auditToken` names, which `facts`
    /// describe.
    public init(auditToken: Data, facts: ServerFacts) {
        self.auditToken = auditToken
        self.facts = facts
    }
}

/// Why the CLI won't talk to the socket's listener.
public enum ServerDenial: Equatable, Sendable {
    /// The listener runs as another user.
    case otherUser(uid: UInt32)

    /// The listener isn't Sashwire.app, or couldn't be checked.
    case notSashwire

    /// The first message came from a process other than the listener
    /// checked as the connection was made.
    case otherWriter
}

/// Whether the CLI talks to the socket's listener.
public enum ServerVerdict: Equatable, Sendable {
    /// It is Sashwire.app, running as this user.
    case trusted

    /// It isn't, for this reason.
    case untrusted(ServerDenial)
}

/// The checks the CLI makes of the socket's listener before sending
/// anything: same user, signed as Sashwire.app.
public struct ServerPolicy: Equatable, Sendable {
    /// The user the CLI runs as.
    public let ownerUID: UInt32

    /// The policy for a CLI running as user `ownerUID`.
    public init(ownerUID: UInt32) {
        self.ownerUID = ownerUID
    }

    /// Whether to talk to the listener `facts` describes; nil facts (they
    /// couldn't be gathered) are untrusted. Checks the user first.
    public func evaluate(_ facts: ServerFacts?) -> ServerVerdict {
        guard let facts else {
            return .untrusted(.notSashwire)
        }

        guard facts.uid == ownerUID else {
            return .untrusted(.otherUser(uid: facts.uid))
        }

        guard facts.signature == .satisfiesRequirement else {
            return .untrusted(.notSashwire)
        }

        return .trusted
    }

    /// Whether to go on once the listener's first message has arrived.
    /// `connected` was read as the connection was made; `answered` once
    /// that message had arrived, so it names the process that wrote it.
    /// Both must pass `evaluate(_:)`, the connect-time one first, and name
    /// one process. Nil readings (they couldn't be taken) are untrusted.
    public func evaluate(connected: ServerReading?, answered: ServerReading?) -> ServerVerdict {
        for reading in [connected, answered] {
            let verdict = evaluate(reading?.facts)
            guard verdict == .trusted else {
                return verdict
            }
        }

        guard connected?.auditToken == answered?.auditToken else {
            return .untrusted(.otherWriter)
        }

        return .trusted
    }
}
