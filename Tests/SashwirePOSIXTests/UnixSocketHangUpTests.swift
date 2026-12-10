import Foundation
import Synchronization
import Testing

@testable import SashwirePOSIX

// Waiting for a socket's peer to hang up without reading what it sends.
@Suite("Unix socket: waiting for a hang-up", .timeLimit(.minutes(1)))
struct UnixSocketHangUpTests {
    @Test("the wait ends when the peer closes, and what it sent stays unread")
    func endsOnPeerClose() async throws {
        let (first, second) = try UnixSocket.pair()
        try await second.write([Data("hi".utf8)])

        second.close()
        try await first.waitForHangUp()

        #expect(try await readExactly(2, from: first) == Data("hi".utf8))
    }

    // Bytes are already waiting when the wait starts, and more come while
    // it waits: neither ends it.
    @Test("bytes from the peer don't end the wait")
    func bytesDontEnd() async throws {
        let (first, second) = try UnixSocket.pair()
        try await second.write([Data("x".utf8)])
        let ended = Mutex(false)
        let waiting = Task {
            try await first.waitForHangUp()
            ended.withLock { $0 = true }
        }
        try await waitForPendingOperation(on: first.stream)

        try await second.write([Data("y".utf8)])
        // A round trip the other way, so the wait has had time to see both.
        try await first.write([Data("p".utf8)])
        #expect(try await readExactly(1, from: second) == Data("p".utf8))
        #expect(!ended.withLock { $0 })

        second.close()
        try await waiting.value
        #expect(try await readExactly(2, from: first) == Data("xy".utf8))
    }

    @Test("closing the socket ends its wait")
    func closeEnds() async throws {
        let (first, second) = try UnixSocket.pair()
        let waiting = Task { try await first.waitForHangUp() }
        try await waitForPendingOperation(on: first.stream)

        first.close()

        _ = try? await waiting.value
        // The peer was open throughout, so close() ended the wait.
        #expect(try await second.read(upTo: 1).isEmpty)
    }

    @Test("a wait after close throws EBADF")
    func afterCloseThrows() async throws {
        let (first, second) = try UnixSocket.pair()
        first.close()

        await #expect(throws: SystemError(call: "kevent", code: EBADF)) {
            try await first.waitForHangUp()
        }
        withExtendedLifetime(second) {}
    }
}
