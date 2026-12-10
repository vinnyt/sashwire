import Foundation

// The listener's socket file in the file system: which file a path names,
// what may be there, and removing only the file the listener made.
enum SocketFile {
    // Which file a path names: its device and inode, which stay the same
    // for as long as the file exists, whatever its path comes to name.
    struct Identity: Equatable, Sendable {
        let device: dev_t
        let inode: ino_t

        init(_ info: stat) {
            device = info.st_dev
            inode = info.st_ino
        }
    }

    // The socket file's mode: only its owner may connect.
    static let mode: mode_t = 0o600

    // The bits of a file mode that hold its permissions, special bits too.
    private static let permissionBits: mode_t = 0o7777

    // What lstat reports for `path`, or nil when nothing is there.
    static func status(of path: String) throws(SystemError) -> stat? {
        var info = stat()
        do throws(SystemError) {
            _ = try SystemCall.check(lstat(path, &info), "lstat")
        } catch {
            guard error.code == ENOENT else {
                throw error
            }

            return nil
        }
        return info
    }

    // Throws unless `info` describes a socket this user owns: a symlink
    // throws `.socketIsSymlink`, anything else but a socket `.notASocket`,
    // and another user's socket `.socketWrongOwner`.
    static func requireOwnSocket(_ info: stat) throws(SocketSetupError) {
        switch info.st_mode & S_IFMT {
        case S_IFSOCK:
            break
        case S_IFLNK:
            throw .socketIsSymlink
        default:
            throw .notASocket
        }
        guard info.st_uid == geteuid() else {
            throw .socketWrongOwner(uid: info.st_uid)
        }
    }

    // Throws unless `info`, read after setting the mode, describes the
    // socket file `identity` names, with exactly `mode`: what
    // `requireOwnSocket` throws, then `bind`/EADDRINUSE when another socket
    // took the path, or `fchmodat`/EPERM when the mode didn't hold.
    static func requireSetUp(_ info: stat, as identity: Identity) throws(SocketSetupError) {
        try requireOwnSocket(info)
        guard Identity(info) == identity else {
            throw .system(SystemError(call: "bind", code: EADDRINUSE))
        }
        guard info.st_mode & permissionBits == mode else {
            throw .system(SystemError(call: "fchmodat", code: EPERM))
        }
    }

    // Removes `path` if it's still the file `identity` names; leaves
    // anything else alone.
    static func remove(at path: String, ifStill identity: Identity) throws(SystemError) {
        guard let info = try status(of: path), Identity(info) == identity else {
            return
        }

        do throws(SystemError) {
            _ = try SystemCall.check(unlink(path), "unlink")
        } catch {
            // ENOENT: removed meanwhile, which is all this wanted.
            guard error.code == ENOENT else {
                throw error
            }
        }
    }

    // `remove`, leaving the file in place if it can't be removed: the
    // callers have nothing better to do, and the next `UnixListener.bind`
    // removes what is then a stale socket file.
    static func removeQuietly(at path: String, ifStill identity: Identity) {
        do throws(SystemError) {
            try remove(at: path, ifStill: identity)
        } catch {
            return
        }
    }
}
