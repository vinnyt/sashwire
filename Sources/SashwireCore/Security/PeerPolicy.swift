// Decides whether Sashwire.app answers a connecting process. The OS
// adapters gather the facts (the peer by audit token; its ancestors by
// parent PID); this file only judges them. No environment variable,
// switch or build flag relaxes any check.

/// How a process's code signature compares with a `CodeRequirements`
/// requirement.
public enum PeerSignature: Equatable, Sendable {
    /// The process has no code signature.
    case unsigned

    /// The process is signed but fails the requirement. `teamID` and
    /// `identifier` are the signature's own, nil when it has none (an ad
    /// hoc signature has no team). They come from the peer: never trust
    /// them, and sanitise them before display.
    case failsRequirement(teamID: String?, identifier: String?)

    /// The process satisfies the requirement.
    case satisfiesRequirement
}

/// Whether a running process has the hardened runtime, as the kernel
/// reports it for that process. The hardened runtime refuses debuggers and
/// injected libraries unless the program's entitlements allow them.
public enum PeerRuntime: Equatable, Sendable {
    /// The process runs with the hardened runtime, without
    /// `get-task-allow`, so no debugger may attach to it.
    case hardened

    /// It doesn't, it allows debuggers, or that couldn't be read.
    case notHardened
}

/// A process above the peer in its process tree.
public struct PeerAncestor: Equatable, Sendable {
    /// The process's ID, as the walk found it.
    public let pid: Int32

    /// The process's executable path, or nil when it couldn't be read.
    public let path: String?

    /// The process's real user ID.
    public let uid: UInt32

    /// Ancestor `pid`, running `path` as real user `uid`.
    public init(pid: Int32, path: String?, uid: UInt32) {
        self.pid = pid
        self.path = path
        self.uid = uid
    }
}

/// What the OS adapters learned about a connecting process.
public struct PeerFacts: Equatable, Sendable {
    /// The peer's user ID.
    public let uid: UInt32

    /// The peer's signature, checked against `CodeRequirements.cli`.
    public let signature: PeerSignature

    /// Whether the peer runs with the hardened runtime.
    public let runtime: PeerRuntime

    /// The peer's ancestors, parent first.
    public let ancestors: [PeerAncestor]

    /// Where the peer's SSH session connects from, read from the session
    /// process's connection; nil when that couldn't be read. Shown in the
    /// menu, never judged.
    public let client: SessionClient?

    /// Facts about a peer.
    public init(
        uid: UInt32, signature: PeerSignature, runtime: PeerRuntime, ancestors: [PeerAncestor],
        client: SessionClient? = nil
    ) {
        self.uid = uid
        self.signature = signature
        self.runtime = runtime
        self.ancestors = ancestors
        self.client = client
    }
}

/// Why Sashwire.app refused a connecting process.
public enum PeerDenial: Equatable, Sendable {
    /// The peer runs as another user.
    case otherUser(uid: UInt32)

    /// The peer has no code signature.
    case unsigned

    /// The peer is signed by another team, or ad hoc (nil).
    case wrongTeam(String?)

    /// The peer is signed by Sashwire's team under another identifier.
    case wrongIdentifier(String?)

    /// The peer names Sashwire's team and the CLI's identifier but still
    /// fails the requirement, for example an invalid or untrusted chain.
    case invalidSignature

    /// The peer satisfies the CLI's requirement but runs without the
    /// hardened runtime, or with `get-task-allow`, so a debugger could
    /// attach to it, or a library be injected into it, such as one named
    /// in `DYLD_INSERT_LIBRARIES`.
    case notHardened

    /// No ancestor of the peer is the system's SSH server running as root.
    case notInSSHSession

    /// The facts couldn't be gathered. The adapters report this;
    /// `PeerPolicy.evaluate(_:)` never does.
    case unverifiable

    /// The refusal, for the person running the CLI.
    public var message: String {
        switch self {
        case .otherUser:
            "Sashwire.app only accepts connections from its own user."
        case .unsigned, .wrongTeam, .wrongIdentifier, .invalidSignature, .notHardened:
            "Sashwire.app only accepts the sashwire tool signed by its developer. "
                + "Run Sashwire.app/Contents/Helpers/sashwire."
        case .notInSSHSession:
            "sashwire must run inside an SSH session to this Mac (not inside tmux or screen)."
        case .unverifiable:
            "Sashwire.app couldn't verify this connection. Try again."
        }
    }
}

/// Whether Sashwire.app answers a connecting process.
public enum PeerVerdict: Equatable, Sendable {
    /// Answer it.
    case allow

    /// Refuse it, for this reason.
    case deny(PeerDenial)
}

/// The checks Sashwire.app makes of every connecting process, in order:
/// same user, signed as the Sashwire CLI, running with the hardened
/// runtime, inside an SSH session.
public struct PeerPolicy: Equatable, Sendable {
    /// The executables of the system's SSH server: the per-session process
    /// of OpenSSH 9.8 and later, and the listener, which older versions use
    /// for sessions too. Matched by exact path, never by name.
    public static let sshExecutablePaths: Set<String> = [
        "/usr/libexec/sshd-session", "/usr/sbin/sshd",
    ]

    /// The real user ID an SSH server ancestor must run as (root). A copy
    /// that the user started doesn't count.
    public static let sshUID: UInt32 = 0

    /// The user Sashwire.app runs as.
    public let ownerUID: UInt32

    /// The policy for an app running as user `ownerUID`.
    public init(ownerUID: UInt32) {
        self.ownerUID = ownerUID
    }

    /// Whether to answer the process `facts` describes. Checks the user,
    /// then the signature, then the runtime, then the ancestry, and
    /// reports the first that fails.
    public func evaluate(_ facts: PeerFacts) -> PeerVerdict {
        guard facts.uid == ownerUID else {
            return .deny(.otherUser(uid: facts.uid))
        }

        if let denial = Self.signatureDenial(facts.signature) {
            return .deny(denial)
        }

        guard facts.runtime == .hardened else {
            return .deny(.notHardened)
        }

        guard facts.ancestors.contains(where: Self.isSSHServer) else {
            return .deny(.notInSSHSession)
        }

        return .allow
    }

    // Nil when the signature satisfies the CLI's requirement. Otherwise the
    // most specific reason it doesn't: team first, then identifier.
    private static func signatureDenial(_ signature: PeerSignature) -> PeerDenial? {
        switch signature {
        case .satisfiesRequirement:
            return nil
        case .unsigned:
            return .unsigned
        case .failsRequirement(let teamID, _) where teamID != CodeRequirements.teamID:
            return .wrongTeam(teamID)
        case .failsRequirement(_, let identifier):
            return identifierDenial(identifier)
        }
    }

    // A signature of Sashwire's team that fails the CLI's requirement: the
    // wrong identifier, or else the signature itself is bad (for example a
    // chain that isn't Apple's).
    private static func identifierDenial(_ identifier: String?) -> PeerDenial {
        guard identifier == CodeRequirements.cliIdentifier else {
            return .wrongIdentifier(identifier)
        }

        return .invalidSignature
    }

    /// The SSH session's own process among `ancestors` (parent first): the
    /// one just below the nearest SSH server running as root, if it runs
    /// an SSH server executable as `uid`. It holds the session's
    /// connection. Nil when there is none.
    ///
    ///     sashwire → zsh → sshd-session (uid) → sshd-session (root) → launchd
    ///                      ^ the session process
    ///
    /// The nearest root one, so an sshd the user started below it, with a
    /// connection from wherever they like, is never taken for it.
    public static func sessionProcess(of uid: UInt32, among ancestors: [PeerAncestor])
        -> PeerAncestor?
    {
        guard let root = ancestors.firstIndex(where: isSSHServer), root > 0 else {
            return nil
        }

        let session = ancestors[root - 1]
        guard session.uid == uid, let path = session.path, sshExecutablePaths.contains(path) else {
            return nil
        }

        return session
    }

    // Root running one of the system's SSH server executables. An
    // unreadable path never matches.
    private static func isSSHServer(_ ancestor: PeerAncestor) -> Bool {
        guard let path = ancestor.path else {
            return false
        }

        return ancestor.uid == sshUID && sshExecutablePaths.contains(path)
    }
}
