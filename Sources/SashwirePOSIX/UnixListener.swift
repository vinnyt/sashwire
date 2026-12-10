import Foundation
import Synchronization

/// A Unix-domain socket listening at a path in the file system.
///
/// `bind(at:)` never takes over a symlink, a file that isn't a socket, a
/// file another user owns, or a socket a program accepts connections on:
/// it removes only a stale socket file. The socket listens only once its
/// file is checked to be this user's socket with mode 0600. Accepted
/// sockets are blocking and close-on-exec and never raise `SIGPIPE`, like
/// every `UnixSocket`.
///
/// On macOS, closing a listening socket doesn't wake an `accept` blocked on
/// it. So `accept()` polls the socket together with a pipe that `close()`
/// writes to, and accepts only once a connection is waiting.
public final class UnixListener: Sendable {
    // How many connections may wait to be accepted.
    private static let backlog = SOMAXCONN

    // poll's timeout for waiting as long as it takes.
    private static let waitForever: Int32 = -1

    // What `accept()` throws once the listener is closed.
    private static let closedError = SystemError(call: "accept", code: EBADF)

    // accept's errors that mean "try again": a signal, a client that gave
    // up while waiting, or a connection that went between poll and accept.
    private static let retriedAcceptCodes: Set<Int32> = [EINTR, ECONNABORTED, EWOULDBLOCK]

    // What adopting an accepted socket throws when its client already
    // closed it: macOS refuses socket options, SO_NOSIGPIPE included, on a
    // socket that is shut down both ways.
    private static let clientGoneError = SystemError(call: "setsockopt", code: EINVAL)

    // The listening socket, non-blocking so accept never waits.
    let listening: FileDescriptorStream

    private let wakeReader: FileDescriptorStream
    private let wakeWriter: FileDescriptorStream
    private let path: String
    private let identity: SocketFile.Identity
    private let closed = Mutex(false)
    private let acceptQueue = DispatchQueue(label: "org.vinnyt.sashwire.listener.accept")

    private init(
        listening: FileDescriptorStream,
        wake: (reader: FileDescriptorStream, writer: FileDescriptorStream),
        path: String,
        identity: SocketFile.Identity
    ) {
        self.listening = listening
        wakeReader = wake.reader
        wakeWriter = wake.writer
        self.path = path
        self.identity = identity
    }

    deinit {
        close()
    }

    /// A listener on a new socket file at `path`, with mode 0600. Whatever
    /// is at `path` already stays unless it's a stale socket file this
    /// user owns: a symlink throws `.socketIsSymlink`, anything but a
    /// socket `.notASocket`, another user's socket `.socketWrongOwner`, and
    /// a socket a program accepts connections on `.liveListener`. Throws
    /// `.pathTooLong`, before any system call, for a path over
    /// `SocketLocation.maxPathBytes` bytes, and `.system` with `bind` and
    /// `EINVAL` for a path that doesn't end in a name (it ends in "/", "."
    /// or ".."), after which the kernel would follow a symlink.
    ///
    /// bind(2) itself follows a symlink, so one planted at `path` after
    /// these checks gets the socket file at its target. The file is checked
    /// after binding, and again after its mode is set: if `path` isn't then
    /// this user's socket, with mode 0600, this throws what the checks
    /// above throw, or `.system` with `bind` and `EADDRINUSE` (another
    /// socket took the path) or `fchmodat` and `EPERM` (the mode didn't
    /// hold), before the socket listens. A socket file bound at a symlink's
    /// target stays there, stale. `SocketDirectory.prepare(_:)` readies
    /// the directory first.
    public static func bind(at path: String) throws(SocketSetupError) -> UnixListener {
        let length = path.utf8.count
        guard length <= SocketLocation.maxPathBytes else {
            throw .pathTooLong(bytes: length)
        }
        guard SocketLocation.endsInName(path) else {
            throw .system(SystemError(call: "bind", code: EINVAL))
        }

        try removeStaleSocket(at: path)
        let wake = try SocketSetupError.wrapping { () throws(SystemError) in try makeWakePipe() }
        let (listening, identity) = try listen(at: path)
        return UnixListener(listening: listening, wake: wake, path: path, identity: identity)
    }

    /// The next client's connection. Waits until one connects. Failures of
    /// one connection that only mean "try again" are handled here: `EINTR`,
    /// `ECONNABORTED` and a connection gone before `accept` are retried, and
    /// a connection its client closed before it was accepted is passed
    /// over. What this throws:
    ///
    /// - `accept` with `EBADF` once `close()` has been called, which ends
    ///   an accept waiting then too. The listener is done.
    /// - `accept` with `EMFILE`, `ENFILE`, `ENOMEM` or `ENOBUFS`: this
    ///   process or the system is short of descriptors or memory. The
    ///   connection stays queued and the listener stays ready, so another
    ///   `accept()` fails again at once: back off before retrying.
    /// - `fcntl` or `setsockopt` failing on the connection just accepted,
    ///   which is closed. Only that connection is lost; accept again.
    ///
    /// Cancelling the calling task doesn't end a waiting accept; `close()`
    /// does. Accepts run one at a time, in the order called.
    public func accept() async throws(SystemError) -> UnixSocket {
        let result = await withCheckedContinuation { continuation in
            acceptQueue.async {
                continuation.resume(returning: self.acceptWaiting())
            }
        }
        return try result.get()
    }

    /// Stops listening: ends a pending `accept()` and removes the socket
    /// file if it's still the one this listener bound, leaving a file that
    /// replaced it. A socket file that can't be removed stays, and the next
    /// `bind(at:)` removes it as stale. Closing twice does nothing.
    public func close() {
        let closing = closed.withLock { isClosed in
            guard !isClosed else {
                return false
            }

            isClosed = true
            return true
        }
        guard closing else {
            return
        }

        wakeAccept()
        SocketFile.removeQuietly(at: path, ifStill: identity)
        listening.close()
        wakeReader.close()
        wakeWriter.close()
    }

    // Whether `close()` has been called.
    private var isClosed: Bool {
        closed.withLock { $0 }
    }

    // A connection accepted on the calling thread, with both descriptors
    // held open while it waits.
    private func acceptWaiting() -> Result<UnixSocket, SystemError> {
        Result { () throws(SystemError) in
            try listening.withDescriptor("accept") { listener throws(SystemError) in
                try wakeReader.withDescriptor("accept") { wake throws(SystemError) in
                    try acceptConnection(listener: listener, wake: wake)
                }
            }
        }
    }

    // Waits for a connection on `listener` and accepts it, or throws
    // `closedError` once `wake` shows that the listener closed.
    private func acceptConnection(listener: Int32, wake: Int32) throws(SystemError) -> UnixSocket {
        while true {
            try Self.waitForReadable(listener, orWake: wake)
            guard !isClosed else {
                throw Self.closedError
            }

            let accepted = Darwin.accept(listener, nil, nil)
            guard accepted == -1 else {
                // Nil: the client already left, so wait for the next one.
                if let socket = try adopt(accepted) {
                    return socket
                }
                continue
            }

            let error = SystemCall.failure("accept")
            guard Self.retriedAcceptCodes.contains(error.code) else {
                throw error
            }
        }
    }

    // `accepted` as a blocking `UnixSocket`; on macOS an accepted socket
    // inherits the listener's non-blocking mode. Nil, with the socket
    // closed, when its client closed it before it was accepted: nothing is
    // left to serve. Closes it and throws `closedError` instead if the
    // listener closed meanwhile.
    private func adopt(_ accepted: Int32) throws(SystemError) -> UnixSocket? {
        let socket: UnixSocket
        do throws(SystemError) {
            socket = try UnixSocket(adopting: accepted)
        } catch {
            guard error == Self.clientGoneError else {
                throw error
            }

            return nil
        }

        try socket.stream.withDescriptor("fcntl") { fileDescriptor throws(SystemError) in
            let flags = try SystemCall.check(fcntl(fileDescriptor, F_GETFL), "fcntl")
            _ = try SystemCall.check(fcntl(fileDescriptor, F_SETFL, flags & ~O_NONBLOCK), "fcntl")
        }
        guard !isClosed else {
            socket.close()
            throw Self.closedError
        }

        return socket
    }

    // Makes the wake pipe readable for good, ending every poll in accept.
    // Writes a byte rather than closing the write end, which a child
    // process being started could briefly hold open too.
    private func wakeAccept() {
        do throws(SystemError) {
            try wakeWriter.withDescriptor("write") { fileDescriptor throws(SystemError) in
                var byte: UInt8 = 0
                _ = try SystemCall.retrying("write") { Darwin.write(fileDescriptor, &byte, 1) }
            }
        } catch {
            // Only the first close() writes, to an empty pipe it holds open.
            assertionFailure("couldn't wake accept: \(error)")
        }
    }

    // Waits until a connection is waiting on `listener` or `wake` is
    // readable, retrying EINTR.
    private static func waitForReadable(_ listener: Int32, orWake wake: Int32) throws(SystemError) {
        var requests = [
            pollfd(fd: listener, events: Int16(POLLIN), revents: 0),
            pollfd(fd: wake, events: Int16(POLLIN), revents: 0),
        ]
        _ = try SystemCall.retrying("poll") {
            Int(poll(&requests, nfds_t(requests.count), waitForever))
        }
    }
}

// Setting up the socket file, and removing it.
extension UnixListener {
    // Leaves `path` free, removing what's there only if it's a stale socket
    // file this user owns; throws if anything else is there.
    private static func removeStaleSocket(at path: String) throws(SocketSetupError) {
        let existing = try SocketSetupError.wrapping { () throws(SystemError) in
            try SocketFile.status(of: path)
        }
        guard let existing else {
            return
        }

        try SocketFile.requireOwnSocket(existing)
        try probe(path)
        try SocketSetupError.wrapping { () throws(SystemError) in
            try SocketFile.remove(at: path, ifStill: SocketFile.Identity(existing))
        }
    }

    // Connects to the socket at `path` to learn whether a program accepts
    // connections there. Returns if none does, so the file is stale, and
    // throws `.liveListener` with that program's credentials if one does.
    private static func probe(_ path: String) throws(SocketSetupError) {
        let connection: UnixSocket
        do throws(ConnectError) {
            connection = try UnixSocket.connect(to: path)
        } catch {
            switch error {
            case .notListening:
                return
            case .pathTooLong(let bytes):
                throw .pathTooLong(bytes: bytes)
            case .system(let failure):
                throw .system(failure)
            }
        }

        defer { connection.close() }
        throw .liveListener(try? connection.peerCredentials())
    }

    // A new socket listening at `path`, which `removeStaleSocket` left
    // free, and the identity of its file. bind(2) follows a symlink planted
    // at `path` since then and binds at its target, so the file is checked
    // after binding and again after setting its mode, and the socket
    // listens only once both checks pass. On failure, closes the socket and
    // removes the file only if it's the one bound; a socket file bound at a
    // symlink's target stays there, stale.
    static func listen(
        at path: String
    ) throws(SocketSetupError) -> (socket: FileDescriptorStream, identity: SocketFile.Identity) {
        let socket = try SocketSetupError.wrapping { () throws(SystemError) in
            try makeListeningSocket()
        }
        do throws(SocketSetupError) {
            let identity = try bindOwnSocket(socket, at: path)
            try restrictAndListen(socket, at: path, as: identity)
            return (socket, identity)
        } catch {
            socket.close()
            throw error
        }
    }

    // Binds `socket` at `path` and returns the identity of the file made,
    // once lstat shows that `path` is a socket this user owns.
    private static func bindOwnSocket(
        _ socket: FileDescriptorStream,
        at path: String
    ) throws(SocketSetupError) -> SocketFile.Identity {
        try SocketSetupError.wrapping { () throws(SystemError) in
            try socket.withDescriptor("bind") { fileDescriptor throws(SystemError) in
                let bound = UnixSocket.withAddress(of: path) { address, length in
                    Darwin.bind(fileDescriptor, address, length)
                }
                _ = try SystemCall.check(bound, "bind")
            }
        }

        let info = try boundStatus(at: path)
        try SocketFile.requireOwnSocket(info)
        return SocketFile.Identity(info)
    }

    // Sets the mode of the socket file `identity` names, checks that `path`
    // still names it with that mode, and starts listening. Removes the file
    // again if any of that fails.
    private static func restrictAndListen(
        _ socket: FileDescriptorStream,
        at path: String,
        as identity: SocketFile.Identity
    ) throws(SocketSetupError) {
        do throws(SocketSetupError) {
            try SocketSetupError.wrapping { () throws(SystemError) in
                _ = try SystemCall.check(
                    fchmodat(AT_FDCWD, path, SocketFile.mode, AT_SYMLINK_NOFOLLOW),
                    "fchmodat"
                )
            }
            try SocketFile.requireSetUp(try boundStatus(at: path), as: identity)
            try SocketSetupError.wrapping { () throws(SystemError) in
                try socket.withDescriptor("listen") { fileDescriptor throws(SystemError) in
                    _ = try SystemCall.check(Darwin.listen(fileDescriptor, backlog), "listen")
                }
            }
        } catch {
            SocketFile.removeQuietly(at: path, ifStill: identity)
            throw error
        }
    }

    // What lstat reports for `path`, where a socket was just bound; ENOENT
    // if nothing is there any more.
    private static func boundStatus(at path: String) throws(SocketSetupError) -> stat {
        let info = try SocketSetupError.wrapping { () throws(SystemError) in
            try SocketFile.status(of: path)
        }
        guard let info else {
            throw .system(SystemError(call: "lstat", code: ENOENT))
        }

        return info
    }

    // A new Unix stream socket, close-on-exec and non-blocking.
    private static func makeListeningSocket() throws(SystemError) -> FileDescriptorStream {
        let socket = FileDescriptorStream(
            fileDescriptor: try SystemCall.check(Darwin.socket(AF_UNIX, SOCK_STREAM, 0), "socket"),
            ownership: .owned
        )
        try socket.withDescriptor("fcntl") { fileDescriptor throws(SystemError) in
            _ = try SystemCall.check(fcntl(fileDescriptor, F_SETFD, FD_CLOEXEC), "fcntl")
            let flags = try SystemCall.check(fcntl(fileDescriptor, F_GETFL), "fcntl")
            _ = try SystemCall.check(fcntl(fileDescriptor, F_SETFL, flags | O_NONBLOCK), "fcntl")
        }
        return socket
    }

    // A new pipe whose ends are close-on-exec.
    private static func makeWakePipe() throws(SystemError) -> (
        reader: FileDescriptorStream, writer: FileDescriptorStream
    ) {
        var descriptors: [Int32] = [-1, -1]
        _ = try SystemCall.check(pipe(&descriptors), "pipe")
        let reader = FileDescriptorStream(fileDescriptor: descriptors[0], ownership: .owned)
        let writer = FileDescriptorStream(fileDescriptor: descriptors[1], ownership: .owned)
        for end in [reader, writer] {
            try end.withDescriptor("fcntl") { fileDescriptor throws(SystemError) in
                _ = try SystemCall.check(fcntl(fileDescriptor, F_SETFD, FD_CLOEXEC), "fcntl")
            }
        }
        return (reader, writer)
    }
}
