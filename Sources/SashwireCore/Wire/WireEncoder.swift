import Foundation

/// Turns messages into bytes for the socket.
public enum WireEncoder {
    /// The bytes of `message`, as segments to write in order.
    ///
    /// Every message is one segment except a frame, which is two: the
    /// header, metadata and dirty rects, then the frame's `pixels` as they
    /// are, sharing their storage rather than copying them.
    ///
    /// Throws `.malformed` when the message breaks a `WireLimits` limit, or
    /// `.messageTooLarge` when it is too long for its type, so this side
    /// never sends what the peer must reject.
    public static func encode(_ message: Message) throws(WireError) -> [Data] {
        if case .frame(let frame) = message {
            return try frameSegments(frame)
        }

        let body = try body(of: message)
        var writer = try header(message.type, bodyBytes: body.count)
        writer.bytes(body)
        return [writer.data]
    }

    // Pixels can be tens of MiB, so they are a segment of their own and
    // never copied into the first.
    private static func frameSegments(_ frame: Frame) throws(WireError) -> [Data] {
        let metadata = try frame.encodedMetadata()
        var writer = try header(.frame, bodyBytes: metadata.count + frame.pixels.count)
        writer.bytes(metadata)
        return [writer.data, frame.pixels]
    }

    // hello has its frozen binary layout; every other type but frame, sent
    // above, sends its validated payload as JSON. None is left without
    // one, so the empty body is only a fallback.
    private static func body(of message: Message) throws(WireError) -> Data {
        if case .hello(let hello) = message {
            return try helloBody(hello)
        }

        guard let payload = message.jsonPayload else {
            return Data()
        }

        return try payload.encoded(as: message.type)
    }

    // Frozen layout: version UInt16, releaseLength UInt16, release UTF-8.
    private static func helloBody(_ hello: Hello) throws(WireError) -> Data {
        let release = Data(hello.release.utf8)
        guard release.count <= WireLimits.maxStringBytes else {
            throw .malformed(.hello)
        }

        var writer = ByteWriter()
        writer.uint16(hello.version)
        writer.uint16(UInt16(release.count))
        writer.bytes(release)
        return writer.data
    }

    // A writer holding the header of a `type` message whose body will be
    // `bodyBytes` long. Refuses a message over its type's size limit, which
    // the peer would reject. The limits are far below UInt32.max, so the
    // length conversion can't trap.
    private static func header(
        _ type: MessageType,
        bodyBytes: Int
    ) throws(WireError) -> ByteWriter {
        let length = bodyBytes + 1
        guard length <= WireLimits.maxLength(for: type) else {
            throw .messageTooLarge(type: type.rawValue, length: length)
        }

        var writer = ByteWriter()
        writer.uint32(UInt32(length))
        writer.uint8(type.rawValue)
        return writer
    }
}
