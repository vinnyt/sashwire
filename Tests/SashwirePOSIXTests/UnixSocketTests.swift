import Foundation
import Testing

@testable import SashwirePOSIX

// Which end of a listener's connection a test acts on.
enum ConnectedSide: Sendable {
    // The socket the listener's accept() returned.
    case accepted

    // The socket UnixSocket.connect(to:) returned.
    case connected
}

@Suite("Unix socket", .timeLimit(.minutes(1)))
struct UnixSocketTests {
    // The size of the kernel's `audit_token_t`.
    private static let auditTokenBytes = 32

    @Test("segments written on one end arrive in order on the other")
    func roundTrip() async throws {
        let (first, second) = try UnixSocket.pair()

        try await first.write([Data("hel".utf8), Data(), Data("lo".utf8)])

        #expect(try await readExactly(5, from: second) == Data("hello".utf8))
    }

    @Test("an 8 MiB write arrives intact")
    func largeWrite() async throws {
        let (first, second) = try UnixSocket.pair()
        let payload = patternBytes(8 << 20)

        async let writing: Void = first.write([payload])
        let received = try await readExactly(payload.count, from: second)
        try await writing

        #expect(received == payload)
    }

    @Test("a write completes while a read is pending on the same socket")
    func writeWhileReadPending() async throws {
        let (first, second) = try UnixSocket.pair()
        let pending = Task { try await first.read(upTo: 16) }
        try await waitForPendingOperation(on: first.stream)

        let payload = patternBytes(1024)
        try await first.write([payload])

        #expect(try await readExactly(payload.count, from: second) == payload)
        try await second.write([Data("x".utf8)])
        #expect(try await pending.value == Data("x".utf8))
    }

    @Test("writing after the peer closed throws EPIPE or ENOTCONN instead of raising SIGPIPE")
    func writeAfterPeerClosedThrowsEPIPE() async throws {
        let (first, second) = try UnixSocket.pair()
        second.close()
        try await waitForDisconnect(of: first)

        await expectWriteFindsPeerGone(on: first)
    }

    @Test("every socket of a pair has SO_NOSIGPIPE set")
    func pairSetsNoSigPipe() throws {
        let (first, second) = try UnixSocket.pair()

        for socket in [first, second] {
            var value: Int32 = 0
            var length = socklen_t(MemoryLayout<Int32>.size)
            let fileDescriptor = socket.stream.fileDescriptor
            #expect(getsockopt(fileDescriptor, SOL_SOCKET, SO_NOSIGPIPE, &value, &length) == 0)
            #expect(value != 0)
        }
    }

    @Test("closing a socket ends its pending read")
    func closeUnblocksRead() async throws {
        let (first, second) = try UnixSocket.pair()
        let pending = Task { try await first.read(upTo: 16) }
        try await waitForPendingOperation(on: first.stream)

        first.close()

        #expect(try await pending.value.isEmpty)
        // The peer was open throughout, so the read ended because of close().
        #expect(try await second.read(upTo: 1).isEmpty)
    }

    @Test("closing a socket ends its write blocked on a full buffer")
    func closeEndsBlockedWrite() async throws {
        let (first, second) = try UnixSocket.pair()
        let blocked = Task { try await first.write([Data(count: 8 << 20)]) }
        try await waitForPendingOperation(on: first.stream)

        first.close()

        await #expect(throws: SystemError(call: "write", code: EPIPE)) {
            try await blocked.value
        }
        // The peer never read and stayed open: close() ended the write.
        withExtendedLifetime(second) {}
    }

    @Test("after close no read or write reaches a reused descriptor number")
    func noIOAfterClose() async throws {
        // The peer stays open, so only the closed socket's number is free.
        let (first, second) = try UnixSocket.pair()
        first.close()

        // Likely reuses that number. Both ends of a socket pair can be read
        // and written, so a stale read or write would show on either.
        let probe = try makeSocketPair()
        defer {
            close(probe.first)
            close(probe.second)
        }
        try sendByte(7, on: probe.first)
        try sendByte(9, on: probe.second)

        await #expect(throws: SystemError(call: "read", code: EBADF)) {
            try await first.read(upTo: 1)
        }
        await #expect(throws: SystemError(call: "write", code: EBADF)) {
            try await first.write([Data("stale".utf8)])
        }

        // Each end holds only its peer's byte: nothing taken, nothing added.
        #expect(pendingBytes(on: probe.second) == Data([7]))
        #expect(pendingBytes(on: probe.first) == Data([9]))
        withExtendedLifetime(second) {}
    }

    @Test("every socket of a pair is closed on exec")
    func pairSetsCloseOnExec() throws {
        let (first, second) = try UnixSocket.pair()

        for socket in [first, second] {
            let flags = fcntl(socket.stream.fileDescriptor, F_GETFD)
            #expect(flags != -1)
            #expect(flags & FD_CLOEXEC != 0)
        }
    }

    @Test("closing twice is harmless")
    func closeTwice() async throws {
        let (first, _) = try UnixSocket.pair()

        first.close()
        first.close()

        await #expect(throws: SystemError(call: "read", code: EBADF)) {
            try await first.read(upTo: 1)
        }
    }

    @Test("adopting a descriptor that isn't a socket throws and closes it")
    func adoptingNonSocketThrows() throws {
        let (readEnd, writeEnd) = try makePipe()
        defer { close(readEnd) }

        #expect(throws: SystemError(call: "setsockopt", code: ENOTSOCK)) {
            try UnixSocket(adopting: writeEnd)
        }
        #expect(becomesReadable(readEnd))
    }

    @Test("connecting where no file exists is not listening")
    func connectMissingIsNotListening() throws {
        let temp = try TempDirectory()
        defer { temp.remove() }

        #expect(throws: ConnectError.notListening) {
            try UnixSocket.connect(to: temp.appending(SocketLocation.socketName))
        }
    }

    @Test("connecting to a stale socket file is not listening")
    func connectStaleIsNotListening() throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let path = temp.appending(SocketLocation.socketName)
        try StaleSocket.make(at: path)

        #expect(throws: ConnectError.notListening) {
            try UnixSocket.connect(to: path)
        }
    }

    @Test("connecting under a regular file is a system error")
    func connectUnderFileFails() throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let file = try temp.makeFile("file")

        #expect(throws: ConnectError.system(SystemError(call: "connect", code: ENOTDIR))) {
            try UnixSocket.connect(to: "\(file)/\(SocketLocation.socketName)")
        }
    }

    @Test("a connected client sees the listener's credentials")
    func clientSeesListenerCredentials() throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let path = temp.appending(SocketLocation.socketName)
        let listener = try UnixListener.bind(at: path)
        defer { listener.close() }

        let credentials = try UnixSocket.connect(to: path).peerCredentials()

        #expect(credentials.uid == getuid())
        #expect(credentials.pid == getpid())
        #expect(credentials.auditToken.bytes.count == Self.auditTokenBytes)
    }

    @Test(
        "writing after the peer closed throws EPIPE or ENOTCONN on a listener's connection",
        arguments: [ConnectedSide.accepted, .connected]
    )
    func writeAfterPeerClosedThrowsEPIPE(side: ConnectedSide) async throws {
        let temp = try TempDirectory()
        defer { temp.remove() }
        let path = temp.appending(SocketLocation.socketName)
        let listener = try UnixListener.bind(at: path)
        defer { listener.close() }
        let client = try UnixSocket.connect(to: path)
        let accepted = try await listener.accept()
        let (writer, peer) = side == .accepted ? (accepted, client) : (client, accepted)

        peer.close()
        try await waitForDisconnect(of: writer)

        await expectWriteFindsPeerGone(on: writer)
    }
}
