/// Why bytes from a peer could not be decoded as wire messages, or a
/// message could not be encoded.
public enum WireError: Error, Equatable, Sendable {
    /// A message declared a length of zero, so it has no type byte.
    case emptyMessage

    /// A message's length, declared by the peer or of a message being
    /// encoded, is above the limit for its type.
    case messageTooLarge(type: UInt8, length: Int)

    /// The type byte is not a known `MessageType`.
    case unknownType(UInt8)

    /// The peer sent another message before `hello`.
    case handshakeRequired

    /// The peer sent `hello` again after the handshake.
    case unexpectedHandshake

    /// The peer speaks a different protocol version.
    case versionMismatch(peer: UInt16)

    /// A message body does not fit its type's layout or limits.
    case malformed(MessageType)

    /// The input ended partway through a value or message: `bytes` is how
    /// many bytes a read was short or, when a stream ends, how many unread
    /// bytes were left.
    case truncated(bytes: Int)
}
