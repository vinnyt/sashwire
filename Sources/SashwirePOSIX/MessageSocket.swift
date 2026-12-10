import Foundation
import SashwireCore

/// Misuse of a `MessageSocket`.
public enum MessageSocketError: Error, Equatable, Sendable {
    /// `receive()` was called while another call was still waiting.
    case alreadyReceiving
}

/// Sends and receives wire-protocol messages over a Unix socket.
///
/// Any number of tasks may send at once; each message goes out whole.
/// Only one task may receive at a time. A pending `receive()` never holds
/// up a send.
public actor MessageSocket {
    // Bytes asked for per read; the socket returns what it has.
    private static let readBytes = 64 * 1024

    private let socket: UnixSocket
    private var decoder: WireDecoder

    // Whether a `receive()` is in progress. The actor runs other calls
    // while one waits for bytes, so a second receive must be refused, or
    // both would feed the decoder and could reorder the stream.
    private var receiving = false

    /// Messages over `socket`, whose peer must speak protocol `version`.
    public init(_ socket: UnixSocket, expecting version: UInt16 = SashwireVersion.protocolVersion) {
        self.socket = socket
        decoder = WireDecoder(expecting: version)
    }

    /// Sends `message`. Throws `WireError` if it can't be encoded, or
    /// `SystemError` if the socket fails, such as `EPIPE` or `ENOTCONN`
    /// after the peer has gone.
    public func send(_ message: Message) async throws {
        let segments = try WireEncoder.encode(message)
        try await socket.write(segments)
    }

    /// The next message, or nil when the peer closed between messages.
    /// Throws `WireError` for bytes that break the protocol, including a
    /// peer that closed partway through a message, and `SystemError` if
    /// the socket fails. Throws `MessageSocketError.alreadyReceiving` if
    /// another `receive()` is still waiting.
    public func receive() async throws -> Message? {
        guard !receiving else {
            throw MessageSocketError.alreadyReceiving
        }

        receiving = true
        defer { receiving = false }
        return try await nextMessage()
    }

    /// Returns once the peer has closed its end, or once this socket is
    /// closed, without reading: what the peer sent stays for `receive()`.
    /// Throws `SystemError` when the wait can't be set up.
    public nonisolated func waitForHangUp() async throws {
        try await socket.waitForHangUp()
    }

    /// Closes the socket; a pending `receive()` returns nil or throws.
    public nonisolated func close() {
        socket.close()
    }

    // Decodes buffered bytes, reading more until a message is whole.
    private func nextMessage() async throws -> Message? {
        while true {
            if let message = try decoder.next() {
                return message
            }

            let bytes = try await socket.read(upTo: Self.readBytes)
            guard !bytes.isEmpty else {
                try decoder.finish()
                return nil
            }

            decoder.append(bytes)
        }
    }
}
