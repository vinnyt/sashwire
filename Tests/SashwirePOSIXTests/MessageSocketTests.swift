import Foundation
import Testing

@testable import SashwireCore
@testable import SashwirePOSIX

@Suite("Message socket", .timeLimit(.minutes(1)))
struct MessageSocketTests {
    @Test("each side receives the other's hello")
    func helloBothWays() async throws {
        let (first, second) = try messageSocketPair()

        try await first.send(.hello(.current))
        try await second.send(.hello(.current))

        #expect(try await first.receive() == .hello(.current))
        #expect(try await second.receive() == .hello(.current))
    }

    @Test("a peer closing between messages ends receiving with nil")
    func cleanEOFIsNil() async throws {
        let (first, second) = try messageSocketPair()
        try await second.send(.hello(.current))

        second.close()

        #expect(try await first.receive() == .hello(.current))
        #expect(try await first.receive() == nil)
    }

    @Test("waiting for a hang-up ends when the peer closes, and leaves its message unread")
    func hangUpLeavesMessage() async throws {
        let (first, second) = try messageSocketPair()
        try await second.send(.hello(.current))

        second.close()
        try await first.waitForHangUp()

        #expect(try await first.receive() == .hello(.current))
        #expect(try await first.receive() == nil)
    }

    @Test("a peer closing partway through a message is an error")
    func truncatedEOFThrows() async throws {
        let (local, peer) = try UnixSocket.pair()
        let socket = MessageSocket(local)
        try await peer.write(try WireEncoder.encode(.hello(.current)) + [Data([0, 0, 0])])

        peer.close()

        #expect(try await socket.receive() == .hello(.current))
        await #expect(throws: WireError.truncated(bytes: 3)) {
            try await socket.receive()
        }
    }

    @Test("a peer speaking another protocol version is reported")
    func versionMismatchSurfaces() async throws {
        let (first, second) = try messageSocketPair()

        try await second.send(.hello(Hello(version: 1, release: "2.0.0")))

        await #expect(throws: WireError.versionMismatch(peer: 1)) {
            try await first.receive()
        }
    }

    @Test("a 1920 × 1080 frame arrives intact")
    func largeFrame() async throws {
        let (sender, receiver) = try messageSocketPair()
        let frame = testFrame(number: 1, width: 1920, height: 1080)

        async let sending: Void = send([.hello(.current), .frame(frame)], on: sender)

        #expect(try await receiver.receive() == .hello(.current))
        #expect(try await receiver.receive() == .frame(frame))
        try await sending
    }

    @Test("concurrent sends arrive as whole messages")
    func concurrentSendsDoNotInterleave() async throws {
        let (sender, receiver) = try messageSocketPair()
        let messages = (0..<50).map(mixedMessage)
        try await sender.send(.hello(.current))

        async let sending: Void = withThrowingTaskGroup(of: Void.self) { group in
            for message in messages {
                group.addTask { try await sender.send(message) }
            }
            try await group.waitForAll()
        }

        #expect(try await receiver.receive() == .hello(.current))
        var expected = messages
        for _ in messages {
            let message = try #require(try await receiver.receive())
            let index = try #require(expected.firstIndex(of: message))
            expected.remove(at: index)
        }
        try await sending
        #expect(expected.isEmpty)
    }

    @Test("a send completes while a receive is pending")
    func sendWhileReceivePending() async throws {
        let (local, peer) = try UnixSocket.pair()
        let socket = MessageSocket(local)
        let remote = MessageSocket(peer)
        let pending = Task { try await socket.receive() }
        try await waitForPendingOperation(on: local.stream)

        try await socket.send(.hello(.current))

        #expect(try await remote.receive() == .hello(.current))
        try await remote.send(.hello(.current))
        #expect(try await pending.value == .hello(.current))
    }

    @Test("a second receive while one is pending throws instead of sharing the bytes")
    func concurrentReceiveThrows() async throws {
        let (local, peer) = try UnixSocket.pair()
        let socket = MessageSocket(local)
        let remote = MessageSocket(peer)
        let pending = Task { try await socket.receive() }
        try await waitForPendingOperation(on: local.stream)

        await #expect(throws: MessageSocketError.alreadyReceiving) {
            try await socket.receive()
        }

        try await remote.send(.hello(.current))
        #expect(try await pending.value == .hello(.current))
        try await remote.send(.listRequest(1))
        #expect(try await socket.receive() == .listRequest(1))
    }

    // Two message sockets connected to each other.
    private func messageSocketPair() throws -> (MessageSocket, MessageSocket) {
        let (first, second) = try UnixSocket.pair()
        return (MessageSocket(first), MessageSocket(second))
    }

    // Sends `messages` in order.
    private func send(_ messages: [Message], on socket: MessageSocket) async throws {
        for message in messages {
            try await socket.send(message)
        }
    }

    // Message `number` of a mix of frames larger than a socket buffer and
    // small control messages.
    private func mixedMessage(_ number: Int) -> Message {
        switch number % 3 {
        case 0:
            .frame(testFrame(number: number, width: 128, height: 128))
        case 1:
            .hide(windowID: UInt32(number))
        default:
            .listRequest(1)
        }
    }

    // A frame without row padding whose pixels and sequence vary with `number`.
    private func testFrame(number: Int, width: UInt32, height: UInt32) -> Frame {
        let bytesPerRow = width * 4
        var pixels = patternBytes(Int(height * bytesPerRow))
        pixels[0] = UInt8(truncatingIfNeeded: number)
        return Frame(
            windowID: 1,
            sequence: UInt64(number),
            width: width,
            height: height,
            bytesPerRow: bytesPerRow,
            dirtyRects: [],
            pixels: pixels
        )
    }
}
