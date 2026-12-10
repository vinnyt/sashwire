import Foundation
import Testing

@testable import SashwirePOSIX

@Suite("Socket directory")
struct SocketDirectoryTests {
    @Test("a missing directory is created with mode 0700")
    func createsWith0700() throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let path = temp.appending(SocketLocation.directoryName)

        try SocketDirectory.prepare(path)

        let info = try fileStatus(path)
        #expect(info.st_mode & S_IFMT == S_IFDIR)
        #expect(info.st_mode & permissionBits == 0o700)
    }

    @Test("an existing directory with a looser mode is tightened to 0700")
    func tightensLooseMode() throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let path = try temp.makeDirectory(SocketLocation.directoryName, mode: 0o777)

        try SocketDirectory.prepare(path)

        #expect(try fileStatus(path).st_mode & permissionBits == 0o700)
    }

    @Test("a symlink to a directory is refused and its target left unchanged")
    func refusesSymlinkDirectory() throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let target = try temp.makeDirectory("target", mode: 0o755)
        let link = try temp.makeSymlink(SocketLocation.directoryName, to: target)

        #expect(throws: SocketSetupError.directoryIsSymlink) {
            try SocketDirectory.prepare(link)
        }
        #expect(try fileStatus(target).st_mode & permissionBits == 0o755)
        #expect(try fileStatus(link).st_mode & S_IFMT == S_IFLNK)
    }

    @Test("a regular file is refused")
    func refusesFile() throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let path = try temp.makeFile(SocketLocation.directoryName)

        #expect(throws: SocketSetupError.notADirectory) {
            try SocketDirectory.prepare(path)
        }
        #expect(try fileStatus(path).st_mode & S_IFMT == S_IFREG)
    }

    @Test("a directory another user owns is refused")
    func refusesForeignOwner() {
        #expect(throws: SocketSetupError.directoryWrongOwner(uid: 0)) {
            try SocketDirectory.prepare("/usr")
        }
    }

    @Test("a directory whose parent is missing is a system error")
    func missingParentFails() throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let path = temp.appending("missing/\(SocketLocation.directoryName)")

        #expect(throws: SocketSetupError.system(SystemError(call: "mkdir", code: ENOENT))) {
            try SocketDirectory.prepare(path)
        }
    }

    @Test("a directory this user can't read is a system error")
    func unreadableDirectoryFails() throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let path = try temp.makeDirectory(SocketLocation.directoryName, mode: 0)
        defer { chmod(path, 0o700) }

        #expect(throws: SocketSetupError.system(SystemError(call: "open", code: EACCES))) {
            try SocketDirectory.prepare(path)
        }
    }

    @Test(
        "a path that doesn't end in a name is refused before anything is followed",
        arguments: ["/", "/.", "/.."]
    )
    func refusesPathNotEndingInName(suffix: String) throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let parent = try temp.makeDirectory("parent", mode: 0o755)
        let target = try temp.makeDirectory("parent/target", mode: 0o755)
        let link = try temp.makeSymlink(SocketLocation.directoryName, to: target)

        #expect(throws: SocketSetupError.system(SystemError(call: "mkdir", code: EINVAL))) {
            try SocketDirectory.prepare(link + suffix)
        }
        #expect(try fileStatus(target).st_mode & permissionBits == 0o755)
        #expect(try fileStatus(parent).st_mode & permissionBits == 0o755)
    }
}
