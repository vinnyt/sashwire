import SashwireCore

/// How a CLI session ended.
public enum SessionEnd: Equatable, Sendable {
    /// The CLI closed the connection.
    case peerClosed

    /// The CLI speaks protocol version `peer`, which this app doesn't.
    case versionMismatch(peer: UInt16)

    /// The CLI sent a message that broke the protocol.
    case protocolError

    /// Reading from or writing to the socket failed.
    case ioError

    /// The app stopped the session, as when it stops serving.
    case cancelled
}

/// Something Sashwire.app logs.
///
/// Logs hold session start and stop, window IDs and typed errors only.
/// `description` is fixed text, case names and numbers: never a title, app
/// name, key or any string the peer sent, such as the team in
/// `PeerDenial.wrongTeam`.
public enum SessionEvent: CustomStringConvertible, Equatable, Sendable {
    /// A CLI connected and passed the peer checks.
    case started

    /// A connecting process was refused.
    case denied(PeerDenial)

    /// A window started being shared.
    case sharing(windowID: UInt32)

    /// A window stopped being shared.
    case stoppedSharing(windowID: UInt32)

    /// A window resized to fit its pane couldn't be put back when its
    /// last share stopped.
    case windowNotPutBack(windowID: UInt32)

    /// A shared window is left at its size, as its size can't be set or
    /// it is in full screen; its picture is scaled to fit its pane.
    case windowKeptSize(windowID: UInt32)

    /// A window brought onto the Mac's screen for a share couldn't be sent
    /// back to the Dock, or its app hidden again, once its last share
    /// ended.
    case windowNotSentBack(windowID: UInt32)

    /// A session ended.
    case ended(SessionEnd)

    /// A session's request was refused because Sashwire.app is missing a
    /// permission, so setup can ask for it.
    case permissionMissing(PermissionKind)

    /// Another program holds Sashwire's socket, so the app doesn't serve.
    case socketHeldByOtherProgram

    /// The app couldn't set up its socket.
    case socketSetupFailed

    /// Accepting a connection failed.
    case acceptFailed

    /// At launch, the app couldn't read whether its volume is read-only,
    /// so it started anyway. The line names no path.
    case installLocationUnknown

    /// The log line, such as `sharing window 42` or
    /// `session denied: wrongTeam`.
    public var description: String {
        switch self {
        case .started: "session started"
        case .denied(let denial): "session denied: \(Self.name(of: denial))"
        case .sharing(let windowID): "sharing window \(windowID)"
        case .stoppedSharing(let windowID): "stopped sharing window \(windowID)"
        case .windowNotPutBack(let windowID): "window \(windowID) not put back"
        case .windowKeptSize(let windowID): "window \(windowID) keeps its size"
        case .windowNotSentBack(let windowID): "window \(windowID) not sent back"
        case .ended(let end): "session ended: \(Self.name(of: end))"
        case .permissionMissing(let kind): "permission missing: \(kind.rawValue)"
        case .socketHeldByOtherProgram: "socket held by another program"
        case .socketSetupFailed: "socket setup failed"
        case .acceptFailed: "accept failed"
        case .installLocationUnknown: "install location unknown"
        }
    }

    // The case name only: associated values can carry the peer's strings.
    private static func name(of denial: PeerDenial) -> String {
        switch denial {
        case .otherUser: "otherUser"
        case .unsigned: "unsigned"
        case .wrongTeam: "wrongTeam"
        case .wrongIdentifier: "wrongIdentifier"
        case .invalidSignature: "invalidSignature"
        case .notHardened: "notHardened"
        case .notInSSHSession: "notInSSHSession"
        case .unverifiable: "unverifiable"
        }
    }

    private static func name(of end: SessionEnd) -> String {
        switch end {
        case .peerClosed: "peerClosed"
        case .versionMismatch(let peer): "versionMismatch \(peer)"
        case .protocolError: "protocolError"
        case .ioError: "ioError"
        case .cancelled: "cancelled"
        }
    }
}
