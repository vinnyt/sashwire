import Foundation
import Testing

@testable import SashwirePOSIX

@Suite("Unix listener", .timeLimit(.minutes(1)))
struct UnixListenerTests {
    // A socket other programs listen on, owned by root.
    private static let foreignSocket = "/var/run/mDNSResponder"

    // How many accepts `expectServes` tries: an earlier, closed connection
    // and the client's.
    private static let connectionsBeforeClient = 2

    @Test("the socket file is a socket with mode 0600")
    func socketIs0600() throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let path = temp.appending(SocketLocation.socketName)
        let listener = try UnixListener.bind(at: path)
        defer { listener.close() }

        let info = try fileStatus(path)
        #expect(info.st_mode & S_IFMT == S_IFSOCK)
        #expect(info.st_mode & permissionBits == 0o600)
    }

    @Test("a symlink at the socket path is refused and left in place")
    func refusesSymlinkSocket() throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let target = try temp.makeFile("target")
        let path = try temp.makeSymlink(SocketLocation.socketName, to: target)

        #expect(throws: SocketSetupError.socketIsSymlink) {
            try UnixListener.bind(at: path)
        }
        #expect(try fileStatus(path).st_mode & S_IFMT == S_IFLNK)
    }

    @Test("a regular file at the socket path is refused and left in place")
    func refusesRegularFile() throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let path = try temp.makeFile(SocketLocation.socketName)

        #expect(throws: SocketSetupError.notASocket) {
            try UnixListener.bind(at: path)
        }
        #expect(try fileStatus(path).st_mode & S_IFMT == S_IFREG)
    }

    @Test(
        "a socket another user owns is refused",
        .enabled(if: FileManager.default.fileExists(atPath: foreignSocket))
    )
    func refusesForeignSocket() {
        #expect(throws: SocketSetupError.socketWrongOwner(uid: 0)) {
            try UnixListener.bind(at: Self.foreignSocket)
        }
    }

    @Test("a stale socket file is replaced by a working listener")
    func removesStaleSocket() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let path = temp.appending(SocketLocation.socketName)
        try StaleSocket.make(at: path)

        let listener = try UnixListener.bind(at: path)
        defer { listener.close() }

        try await expectServes(listener, at: path)
    }

    @Test("binding over a live listener reports its credentials and leaves it serving")
    func reportsLiveListener() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let path = temp.appending(SocketLocation.socketName)
        let first = try UnixListener.bind(at: path)
        defer { first.close() }

        let error = #expect(throws: SocketSetupError.self) {
            try UnixListener.bind(at: path)
        }

        guard case .liveListener(let credentials) = error else {
            Issue.record("expected liveListener, got \(String(describing: error))")
            return
        }
        let peer = try #require(credentials)
        #expect(peer.uid == getuid())
        #expect(peer.pid == getpid())
        try await expectServes(first, at: path)
    }

    @Test("accept passes over a client that closed before being accepted")
    func acceptSkipsClientThatLeft() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let path = temp.appending(SocketLocation.socketName)
        let listener = try UnixListener.bind(at: path)
        defer { listener.close() }

        try UnixSocket.connect(to: path).close()

        try await expectServes(listener, at: path)
    }

    @Test("closing the listener removes its socket file")
    func closeRemovesFile() throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let path = temp.appending(SocketLocation.socketName)
        let listener = try UnixListener.bind(at: path)

        listener.close()

        #expect(!entryExists(path))
    }

    @Test("closing the listener leaves a file that replaced its socket")
    func closeLeavesReplacedFile() throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let path = temp.appending(SocketLocation.socketName)
        let listener = try UnixListener.bind(at: path)
        try #require(unlink(path) == 0)
        try StaleSocket.make(at: path)
        let replacement = try fileStatus(path)

        listener.close()

        #expect(try fileStatus(path).st_ino == replacement.st_ino)
    }

    // The next bind removing the file left behind is `removesStaleSocket`:
    // rebinding here at once could race a child process being started,
    // which holds the closed listening socket open until it execs.
    @Test("closing the listener leaves a socket file it can't remove")
    func closeLeavesFileItCannotRemove() throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let directory = try temp.makeDirectory(SocketLocation.directoryName, mode: 0o700)
        let path = "\(directory)/\(SocketLocation.socketName)"
        let listener = try UnixListener.bind(at: path)
        try #require(chmod(directory, 0o500) == 0)
        defer { chmod(directory, 0o700) }

        listener.close()

        #expect(try fileStatus(path).st_mode & S_IFMT == S_IFSOCK)
    }

    @Test("closing the listener ends a pending accept with EBADF")
    func closeUnblocksAccept() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let listener = try UnixListener.bind(at: temp.appending(SocketLocation.socketName))
        let (doneReader, doneWriter) = try makePipe()
        defer { close(doneReader) }
        let accepting = Task {
            // Closing the pipe tells the test that accept returned.
            defer { close(doneWriter) }
            return try await listener.accept()
        }
        try await waitForPendingOperation(on: listener.listening)

        listener.close()

        // Bounds a failing test; a passing one goes on once accept returns.
        // Waits without blocking: `accepting` needs a cooperative thread
        // to close the pipe, and this test holds one.
        try await waitUntil("accept never returned") { isReadable(doneReader) }
        await #expect(throws: SystemError(call: "accept", code: EBADF)) {
            try await accepting.value
        }
    }

    @Test("accepting after close throws EBADF")
    func acceptAfterCloseThrows() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let listener = try UnixListener.bind(at: temp.appending(SocketLocation.socketName))

        listener.close()

        await #expect(throws: SystemError(call: "accept", code: EBADF)) {
            try await listener.accept()
        }
    }

    @Test("an accepted socket is in blocking mode, though the listener isn't")
    func acceptedSocketBlocks() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let path = temp.appending(SocketLocation.socketName)
        let listener = try UnixListener.bind(at: path)
        defer { listener.close() }
        let client = try UnixSocket.connect(to: path)

        let accepted = try await listener.accept()

        let flags = fcntl(accepted.stream.fileDescriptor, F_GETFL)
        #expect(flags != -1)
        #expect(flags & O_NONBLOCK == 0)
        withExtendedLifetime(client) {}
    }

    @Test("a path longer than 103 bytes is refused before any system call")
    func pathTooLong() {
        let path = "/" + String(repeating: "a", count: SocketLocation.maxPathBytes)

        #expect(throws: SocketSetupError.pathTooLong(bytes: 104)) {
            try UnixListener.bind(at: path)
        }
        #expect(throws: ConnectError.pathTooLong(bytes: 104)) {
            try UnixSocket.connect(to: path)
        }
    }

    @Test("a path of exactly 103 bytes binds and connects")
    func longestPathWorks() async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let nameBytes = SocketLocation.maxPathBytes - temp.path.utf8.count - 1
        try #require(nameBytes > 0, "TMPDIR is too long for a 103-byte socket path")
        let path = temp.appending(String(repeating: "s", count: nameBytes))
        try #require(path.utf8.count == SocketLocation.maxPathBytes)

        let listener = try UnixListener.bind(at: path)
        defer { listener.close() }

        try await expectServes(listener, at: path)
    }

    @Test("a socket path under a regular file is a system error")
    func pathUnderFileFails() throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let file = try temp.makeFile("file")

        #expect(throws: SocketSetupError.system(SystemError(call: "lstat", code: ENOTDIR))) {
            try UnixListener.bind(at: "\(file)/\(SocketLocation.socketName)")
        }
    }

    @Test("a socket path in a missing directory is a system error")
    func missingDirectoryFails() throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let path = temp.appending("missing/\(SocketLocation.socketName)")

        #expect(throws: SocketSetupError.system(SystemError(call: "bind", code: ENOENT))) {
            try UnixListener.bind(at: path)
        }
    }

    @Test("an existing socket that can't be probed is refused and left in place")
    func unprobeableSocketFails() throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let path = temp.appending(SocketLocation.socketName)
        try StaleSocket.make(at: path)
        try #require(chmod(path, 0) == 0)

        #expect(throws: SocketSetupError.system(SystemError(call: "connect", code: EACCES))) {
            try UnixListener.bind(at: path)
        }
        #expect(entryExists(path))
    }

    @Test("a symlink planted after the checks is refused once bound, and nothing listens")
    func refusesSymlinkPlantedBeforeBind() throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let target = temp.appending("target.sock")
        let link = try temp.makeSymlink(SocketLocation.socketName, to: target)

        // `listen(at:)` binds without the checks `bind(at:)` makes first, as
        // when the symlink appears just after them.
        #expect(throws: SocketSetupError.socketIsSymlink) {
            try UnixListener.listen(at: link)
        }

        #expect(try fileStatus(link).st_mode & S_IFMT == S_IFLNK)
        #expect(throws: ConnectError.notListening) {
            try UnixSocket.connect(to: target)
        }
    }

    @Test(
        "a socket path that doesn't end in a name is refused before anything is followed",
        arguments: ["/", "/.", "/.."]
    )
    func refusesPathNotEndingInName(suffix: String) throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let target = temp.appending("target.sock")
        let link = try temp.makeSymlink(SocketLocation.socketName, to: target)

        #expect(throws: SocketSetupError.system(SystemError(call: "bind", code: EINVAL))) {
            try UnixListener.bind(at: link + suffix)
        }
        #expect(!entryExists(target))
    }

    // Expects `listener` to accept a new connection to `path` and receive a
    // byte the client sent. Connections their clients closed before, such
    // as a bind's probe, may come first: they read as closed and are
    // passed over.
    private func expectServes(_ listener: UnixListener, at path: String) async throws {
        let client = try UnixSocket.connect(to: path)
        try await client.write([Data("x".utf8)])

        for _ in 0..<Self.connectionsBeforeClient {
            let received = try await listener.accept().read(upTo: 1)
            if !received.isEmpty {
                #expect(received == Data("x".utf8))
                return
            }
        }
        Issue.record("the client's connection was never accepted")
    }
}
