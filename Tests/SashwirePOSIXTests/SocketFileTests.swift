import Foundation
import Testing

@testable import SashwirePOSIX

@Suite("Socket file")
struct SocketFileTests {
    @Test("after the mode is set, a socket file that took the bound one's path is refused")
    func setUpCheckRefusesReplacedSocket() {
        let bound = Self.ownSocketStatus(mode: 0o600, inode: 2)
        let replacement = Self.ownSocketStatus(mode: 0o600, inode: 3)

        #expect(throws: SocketSetupError.system(SystemError(call: "bind", code: EADDRINUSE))) {
            try SocketFile.requireSetUp(replacement, as: SocketFile.Identity(bound))
        }
    }

    @Test("after the mode is set, a socket file whose mode isn't 0600 is refused")
    func setUpCheckRefusesLooseMode() {
        let bound = Self.ownSocketStatus(mode: 0o644, inode: 2)

        #expect(throws: SocketSetupError.system(SystemError(call: "fchmodat", code: EPERM))) {
            try SocketFile.requireSetUp(bound, as: SocketFile.Identity(bound))
        }
    }

    @Test("after the mode is set, a symlink at the path is refused")
    func setUpCheckRefusesSymlink() {
        let bound = Self.ownSocketStatus(mode: 0o600, inode: 2)
        var link = bound
        link.st_mode = S_IFLNK | 0o755

        #expect(throws: SocketSetupError.socketIsSymlink) {
            try SocketFile.requireSetUp(link, as: SocketFile.Identity(bound))
        }
    }

    @Test("after the mode is set, the bound socket file with mode 0600 passes")
    func setUpCheckAcceptsBoundSocket() throws {
        let bound = Self.ownSocketStatus(mode: 0o600, inode: 2)

        try SocketFile.requireSetUp(bound, as: SocketFile.Identity(bound))
    }

    // What lstat reports for this user's socket with `mode` and `inode`.
    private static func ownSocketStatus(mode: mode_t, inode: ino_t) -> stat {
        var info = stat()
        info.st_mode = S_IFSOCK | mode
        info.st_uid = geteuid()
        info.st_dev = 1
        info.st_ino = inode
        return info
    }
}
