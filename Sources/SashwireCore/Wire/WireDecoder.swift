import Foundation

/// Splits a byte stream from a peer into messages and enforces the
/// handshake: the first message must be a `hello` of the expected version,
/// and no `hello` may follow it.
///
/// Append bytes as they arrive, then call `next()` until it returns nil.
/// Once it throws, the decoder is failed for good: every later `next()` or
/// `finish()` throws the same error, and appended bytes are dropped.
public struct WireDecoder {
    private enum State {
        case awaitingHello
        case ready
        case failed(WireError)
    }

    // A checked header: the type and its declared length (type + body).
    private struct Header {
        let type: MessageType
        let length: Int
    }

    private let expectedVersion: UInt16
    private var buffer = Data()
    private var state = State.awaitingHello

    // Bytes received but not yet decoded.
    var bufferedByteCount: Int {
        buffer.count
    }

    /// A decoder for a new connection whose peer must speak `version`.
    public init(expecting version: UInt16 = SashwireVersion.protocolVersion) {
        expectedVersion = version
    }

    /// Adds bytes received from the peer.
    public mutating func append(_ bytes: Data) {
        // A failed decoder never decodes again, so keeping input would only
        // let a hostile peer grow memory.
        if case .failed = state {
            return
        }

        // After a message is taken, `buffer` is a slice of older storage.
        // Copy the unread bytes to fresh storage before growing it, so
        // consumed bytes are freed instead of kept by every later append.
        if buffer.startIndex != 0 {
            buffer = Data(buffer)
        }
        buffer.append(bytes)
    }

    /// The next whole message, or nil until one is buffered.
    public mutating func next() throws(WireError) -> Message? {
        if case .failed(let error) = state {
            throw error
        }

        do throws(WireError) {
            return try decodeNext()
        } catch {
            state = .failed(error)
            buffer = Data()
            throw error
        }
    }

    /// Call when the peer closes the stream, after `next()` returned nil.
    /// Throws `.truncated(bytes:)` with the count of unread bytes if the
    /// stream ended partway through a message.
    public func finish() throws(WireError) {
        if case .failed(let error) = state {
            throw error
        }

        guard buffer.isEmpty else {
            throw .truncated(bytes: buffer.count)
        }
    }

    private mutating func decodeNext() throws(WireError) -> Message? {
        guard let header = try readHeader() else {
            return nil
        }

        // The length field counts the type byte, which the header includes.
        let messageBytes = WireLimits.headerBytes - 1 + header.length
        guard buffer.count >= messageBytes else {
            return nil
        }

        let body = take(messageBytes).dropFirst(WireLimits.headerBytes)
        return try decodeBody(header.type, body)
    }

    // Checks the header against the limits and the handshake before any of
    // the body is waited for. Nil until the whole header is buffered.
    private func readHeader() throws(WireError) -> Header? {
        var reader = ByteReader(buffer)
        guard let declared = try? reader.uint32() else {
            return nil
        }

        // A zero length has no type byte, so it is known from the length alone.
        guard declared > 0 else {
            throw .emptyMessage
        }

        guard let rawType = try? reader.uint8() else {
            return nil
        }

        guard let type = MessageType(rawValue: rawType) else {
            throw .unknownType(rawType)
        }

        let length = Int(declared)
        guard length <= WireLimits.maxLength(for: type) else {
            throw .messageTooLarge(type: rawType, length: length)
        }

        try checkHandshake(type)
        return Header(type: type, length: length)
    }

    // Before the handshake only hello may arrive; after it, hello may not.
    private func checkHandshake(_ type: MessageType) throws(WireError) {
        switch state {
        case .awaitingHello where type != .hello:
            throw .handshakeRequired
        case .ready where type == .hello:
            throw .unexpectedHandshake
        default:
            return
        }
    }

    private mutating func decodeBody(
        _ type: MessageType,
        _ body: Data
    ) throws(WireError) -> Message {
        switch type {
        case .hello:
            let hello = try decodeHello(body)
            state = .ready
            return .hello(hello)
        case .listRequest:
            return try bodyless(.listRequest, body)
        case .appsRequest:
            return try bodyless(.appsRequest, body)
        case .frame:
            return .frame(try Frame.decoded(from: body))
        default:
            return try Message.decodingJSON(type, from: body)
        }
    }

    // A body-less `message`: any byte after the type is malformed.
    private func bodyless(_ message: Message, _ body: Data) throws(WireError) -> Message {
        guard body.isEmpty else {
            throw .malformed(message.type)
        }

        return message
    }

    // Frozen layout: version UInt16, releaseLength UInt16, release UTF-8.
    // The version is checked before the rest, so a peer of any version
    // learns of a mismatch whatever else its hello holds.
    private func decodeHello(_ body: Data) throws(WireError) -> Hello {
        var reader = ByteReader(body)
        guard let version = try? reader.uint16() else {
            throw .malformed(.hello)
        }

        guard version == expectedVersion else {
            throw .versionMismatch(peer: version)
        }

        guard let length = try? reader.uint16(),
            Int(length) <= WireLimits.maxStringBytes,
            let bytes = try? reader.bytes(Int(length)),
            reader.remaining == 0,
            let release = String(validating: bytes, as: UTF8.self)
        else {
            throw .malformed(.hello)
        }

        return Hello(version: version, release: release)
    }

    // Removes the first `count` bytes from the buffer and returns them.
    private mutating func take(_ count: Int) -> Data {
        guard count < buffer.count else {
            // The message is the whole buffer: hand over its storage rather
            // than copy it (frames can be tens of MiB).
            var whole = Data()
            swap(&whole, &buffer)
            return whole
        }

        // Both halves share the storage; nothing is copied here.
        let end = buffer.startIndex + count
        let message = buffer[..<end]
        buffer = buffer[end...]
        return message
    }
}
