import Foundation

/// Why the socket's directory or socket file couldn't be set up.
public enum SocketSetupError: Error, Equatable, Sendable {
    /// The socket path is longer than `SocketLocation.maxPathBytes` bytes
    /// of UTF-8; `bytes` is its length.
    case pathTooLong(bytes: Int)

    /// The directory's path is a symbolic link, which is never followed.
    case directoryIsSymlink

    /// Something other than a directory is at the directory's path.
    case notADirectory

    /// Another user, `uid`, owns the directory.
    case directoryWrongOwner(uid: UInt32)

    /// The socket's path is a symbolic link, which is never followed.
    case socketIsSymlink

    /// Something other than a socket is at the socket's path.
    case notASocket

    /// Another user, `uid`, owns the socket file.
    case socketWrongOwner(uid: UInt32)

    /// A program already accepts connections on the socket: its
    /// credentials, read right after the probe connected, or nil when they
    /// couldn't be read.
    case liveListener(PeerCredentials?)

    /// A system call failed.
    case system(SystemError)
}

extension SocketSetupError {
    // `body`'s result, with a system error it throws reported as `.system`.
    static func wrapping<Value>(
        _ body: () throws(SystemError) -> Value
    ) throws(SocketSetupError) -> Value {
        do {
            return try body()
        } catch {
            throw .system(error)
        }
    }
}

/// The directory that holds Sashwire's socket, which only its owner may
/// use.
public enum SocketDirectory {
    // The directory's mode: only its owner may list, search or change it.
    private static let mode: mode_t = 0o700

    /// Makes `path` a directory only this user can use. Creates it with
    /// mode 0700 when nothing is there; its parent must exist. Then opens
    /// it without following a symlink, refuses a symlink, anything but a
    /// directory, or a directory another user owns, and sets its mode to
    /// 0700 through the open directory, never through the path, which
    /// could name something else by then. `path` must end in a name:
    /// after a trailing "/", or with "." or "..", the kernel would follow
    /// a symlink before them, so such a path throws `.system` with
    /// `mkdir` and `EINVAL` before any system call.
    public static func prepare(_ path: String) throws(SocketSetupError) {
        guard SocketLocation.endsInName(path) else {
            throw .system(SystemError(call: "mkdir", code: EINVAL))
        }

        try SocketSetupError.wrapping { () throws(SystemError) in try createIfMissing(path) }
        let directory = try openDirectory(path)
        defer { directory.close() }

        let owner = try SocketSetupError.wrapping { () throws(SystemError) in
            try directory.withDescriptor("fstat") { fileDescriptor throws(SystemError) in
                var info = stat()
                _ = try SystemCall.check(fstat(fileDescriptor, &info), "fstat")
                return info.st_uid
            }
        }
        guard owner == geteuid() else {
            throw .directoryWrongOwner(uid: owner)
        }

        try SocketSetupError.wrapping { () throws(SystemError) in
            try directory.withDescriptor("fchmod") { fileDescriptor throws(SystemError) in
                _ = try SystemCall.check(fchmod(fileDescriptor, mode), "fchmod")
            }
        }
    }

    // Makes the directory `path` unless something is there already, which
    // `openDirectory` then checks.
    private static func createIfMissing(_ path: String) throws(SystemError) {
        do throws(SystemError) {
            _ = try SystemCall.check(mkdir(path, mode), "mkdir")
        } catch {
            guard error.code == EEXIST else {
                throw error
            }
        }
    }

    // The directory at `path`, opened without following a symlink.
    private static func openDirectory(_ path: String) throws(SocketSetupError)
        -> FileDescriptorStream
    {
        do throws(SystemError) {
            let fileDescriptor = try SystemCall.check(
                open(path, O_RDONLY | O_NOFOLLOW | O_DIRECTORY | O_CLOEXEC),
                "open"
            )
            return FileDescriptorStream(fileDescriptor: fileDescriptor, ownership: .owned)
        } catch {
            // POSIX says ELOOP for a symlink, but with O_DIRECTORY macOS
            // says ENOTDIR for a symlink as for a file. Both are refused;
            // lstat only picks which refusal to report.
            switch error.code {
            case ELOOP:
                throw .directoryIsSymlink
            case ENOTDIR:
                throw isSymlink(path) ? .directoryIsSymlink : .notADirectory
            default:
                throw .system(error)
            }
        }
    }

    // Whether `path` names a symlink. A failed lstat counts as no: this
    // only words a refusal.
    private static func isSymlink(_ path: String) -> Bool {
        var info = stat()
        guard (try? SystemCall.check(lstat(path, &info), "lstat")) != nil else {
            return false
        }

        return info.st_mode & S_IFMT == S_IFLNK
    }
}
