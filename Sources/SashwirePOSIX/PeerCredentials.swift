import Foundation

/// A process's audit token: the kernel's name for one process. Unlike a
/// PID, a token never comes to name another process once that one exits,
/// so identity checks such as code signing take it. Which process a peer's
/// token names depends on when it was read: see `PeerCredentials`.
public struct AuditToken: Equatable, Sendable {
    /// The kernel's `audit_token_t`, byte for byte: 32 bytes.
    public let bytes: Data
}

/// The process at the other end of a connected Unix socket.
///
/// `uid` is the peer's effective user when its end of the connection was
/// set up: the client's when it connected or, seen from the client, the
/// listener's when it called `listen`.
///
/// `pid` and `auditToken` are what XNU finds when they are read: it looks
/// up the PID that last used the peer's end at the time of the call,
/// normally the process that connected or listened. If another process
/// used that end since, such as a forked child that sent last, they name
/// that process, and reading fails with `EINVAL` once it has exited. So
/// read them at once after `accept()` or `connect(to:)`, before any other
/// `await`. Reading also fails unless the token's effective user is `uid`,
/// which keeps out another user's process.
public struct PeerCredentials: Equatable, Sendable {
    /// The peer's effective user ID.
    public let uid: UInt32

    /// The peer's process ID. Once the peer exits it may name another
    /// process; `auditToken` doesn't.
    public let pid: Int32

    /// The peer's audit token.
    public let auditToken: AuditToken
}

extension PeerCredentials {
    // The `call` of the EAUTH error thrown when the token's effective user
    // isn't the peer's user.
    static let mismatchCall = "peer credentials"

    // The credentials of the peer of the connected socket `fileDescriptor`.
    static func read(from fileDescriptor: Int32) throws(SystemError) -> PeerCredentials {
        var userID: uid_t = 0
        var groupID: gid_t = 0
        _ = try SystemCall.check(getpeereid(fileDescriptor, &userID, &groupID), "getpeereid")

        var token = audit_token_t()
        var size = socklen_t(MemoryLayout<audit_token_t>.size)
        _ = try SystemCall.check(
            getsockopt(fileDescriptor, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &size),
            "getsockopt"
        )
        try SystemCall.checkSize(Int(size), is: MemoryLayout<audit_token_t>.size, "getsockopt")

        return try PeerCredentials(uid: userID, token: token)
    }

    // Credentials from the peer's user `uid` (getpeereid) and its audit
    // `token`. Throws `mismatchCall` with EAUTH when the token's effective
    // user isn't `uid`: then the two describe different processes.
    init(uid: UInt32, token: audit_token_t) throws(SystemError) {
        guard audit_token_to_euid(token) == uid else {
            throw SystemError(call: Self.mismatchCall, code: EAUTH)
        }

        self.init(
            uid: uid,
            pid: audit_token_to_pid(token),
            auditToken: AuditToken(bytes: withUnsafeBytes(of: token) { Data($0) })
        )
    }
}
