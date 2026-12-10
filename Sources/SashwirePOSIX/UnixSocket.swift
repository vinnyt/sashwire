import Foundation

/// Why `UnixSocket.connect(to:)` failed.
public enum ConnectError: Error, Equatable, Sendable {
    /// Nothing listens at the path: no file is there, or a socket file
    /// that no program listens on.
    case notListening

    /// The path is longer than `SocketLocation.maxPathBytes` bytes of
    /// UTF-8; `bytes` is its length.
    case pathTooLong(bytes: Int)

    /// A system call failed for another reason.
    case system(SystemError)
}

/// A connected Unix-domain stream socket.
///
/// Writing after the peer has gone throws `EPIPE`, or `ENOTCONN` when the
/// peer went while the kernel was taking in the write: both mean the peer
/// is gone. It never raises `SIGPIPE`, which would end the whole process.
/// The socket is close-on-exec, so programs this process starts don't
/// inherit it.
public final class UnixSocket: Sendable {
    // connect's errors that mean nothing listens at the path: no file, or
    // a socket file no program listens on.
    private static let notListeningCodes: Set<Int32> = [ENOENT, ECONNREFUSED]

    let stream: FileDescriptorStream

    /// Two sockets connected to each other.
    public static func pair() throws(SystemError) -> (UnixSocket, UnixSocket) {
        var descriptors: [Int32] = [-1, -1]
        _ = try SystemCall.check(socketpair(AF_UNIX, SOCK_STREAM, 0, &descriptors), "socketpair")

        // Both are adopted before either error is thrown, so a failure
        // still closes both descriptors.
        let first = Result { () throws(SystemError) in try UnixSocket(adopting: descriptors[0]) }
        let second = Result { () throws(SystemError) in try UnixSocket(adopting: descriptors[1]) }
        return (try first.get(), try second.get())
    }

    /// A socket connected to the listener at `path`. Throws `.notListening`
    /// when nothing listens there, and `.pathTooLong`, before any system
    /// call, for a path over `SocketLocation.maxPathBytes` bytes.
    public static func connect(to path: String) throws(ConnectError) -> UnixSocket {
        let length = path.utf8.count
        guard length <= SocketLocation.maxPathBytes else {
            throw .pathTooLong(bytes: length)
        }

        do throws(SystemError) {
            let socket = try UnixSocket(
                adopting: SystemCall.check(Darwin.socket(AF_UNIX, SOCK_STREAM, 0), "socket")
            )
            try socket.stream.withDescriptor("connect") { fileDescriptor throws(SystemError) in
                try connect(fileDescriptor, to: path)
            }
            return socket
        } catch {
            guard notListeningCodes.contains(error.code) else {
                throw .system(error)
            }

            throw .notListening
        }
    }

    // Takes ownership of the socket `fileDescriptor`, marks it close-on-exec
    // so programs we start never inherit it, and sets SO_NOSIGPIPE on it.
    // Closes the descriptor if either fails.
    init(adopting fileDescriptor: Int32) throws(SystemError) {
        stream = FileDescriptorStream(fileDescriptor: fileDescriptor, ownership: .owned)

        _ = try SystemCall.check(fcntl(fileDescriptor, F_SETFD, FD_CLOEXEC), "fcntl")

        var enabled: Int32 = 1
        let size = socklen_t(MemoryLayout<Int32>.size)
        _ = try SystemCall.check(
            setsockopt(fileDescriptor, SOL_SOCKET, SO_NOSIGPIPE, &enabled, size),
            "setsockopt"
        )
    }

    /// Up to `count` bytes as soon as any arrive; empty when the peer has
    /// closed or after `close()`.
    public func read(upTo count: Int) async throws(SystemError) -> Data {
        try await stream.read(upTo: count)
    }

    /// Sends every byte of `segments`, in order, never interleaved with
    /// another write. A pending read doesn't hold it up. Throws `EPIPE` or
    /// `ENOTCONN` once the peer has gone.
    public func write(_ segments: [Data]) async throws(SystemError) {
        try await stream.write(segments)
    }

    /// Returns once the peer has closed its end, or once this socket is
    /// closed, without reading: what the peer sent stays unread, and
    /// doesn't end the wait. Throws `EBADF` after `close()`.
    public func waitForHangUp() async throws(SystemError) {
        try await stream.waitForEndOfInput()
    }

    /// The process at the other end. Read it at once after connecting or
    /// accepting, before any other `await`: see `PeerCredentials` for what
    /// each fact means and when. Throws `EBADF` after `close()`.
    public func peerCredentials() throws(SystemError) -> PeerCredentials {
        try stream.withDescriptor("getpeereid") { fileDescriptor throws(SystemError) in
            try PeerCredentials.read(from: fileDescriptor)
        }
    }

    /// Shuts the socket down at once, ending a pending read, and closes it
    /// once no read or write is using it. Later reads and writes throw
    /// `EBADF`.
    public func close() {
        stream.close()
    }

    // `body`'s result, called with `path` as a Unix socket address and the
    // address's length. `path` must be at most `SocketLocation.maxPathBytes`
    // bytes: callers check, so they can report the length their own way.
    static func withAddress<Value>(
        of path: String,
        _ body: (UnsafePointer<sockaddr>, socklen_t) -> Value
    ) -> Value {
        precondition(path.utf8.count <= SocketLocation.maxPathBytes, "socket path too long")

        // The zeroed address ends `path` with at least one NUL byte.
        var address = sockaddr_un()
        let length = socklen_t(MemoryLayout<sockaddr_un>.size)
        address.sun_len = UInt8(length)
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { pathBytes in
            pathBytes.copyBytes(from: path.utf8)
        }
        return withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { generic in
                body(generic, length)
            }
        }
    }

    // Connects the socket `fileDescriptor` to the listener at `path`. Not
    // retried on EINTR: the connection would carry on regardless, and a
    // second connect would fail.
    private static func connect(_ fileDescriptor: Int32, to path: String) throws(SystemError) {
        let result = withAddress(of: path) { address, length in
            Darwin.connect(fileDescriptor, address, length)
        }
        _ = try SystemCall.check(result, "connect")
    }
}
