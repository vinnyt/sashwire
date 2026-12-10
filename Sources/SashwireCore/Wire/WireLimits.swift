/// Size and count limits of the wire protocol. Input beyond a limit is an
/// error, so a hostile or corrupt peer can't force unbounded work.
public enum WireLimits {
    /// Largest length a message other than `frame` may declare (1 MiB).
    public static let maxControlBytes = 1 << 20

    /// Largest length a `frame` message may declare (64 MiB).
    ///
    /// At 4 bytes per BGRA8 pixel this caps a frame at about 16.7 million
    /// pixels, fewer with row padding, so capture must scale its output to
    /// fit: a 6016 × 3384 frame is refused even though each dimension is
    /// within `maxFrameDimension`.
    public static let maxFrameBytes = 64 << 20

    /// Largest frame width or height, in pixels.
    public static let maxFrameDimension = 8192

    /// Most dirty rectangles in one frame.
    public static let maxDirtyRects = 1024

    /// Longest string in a message, in UTF-8 bytes.
    public static let maxStringBytes = 4096

    /// Most windows in one list reply.
    public static let maxListWindows = 4096

    /// Most apps in one apps reply.
    public static let maxInstalledApps = 4096

    /// Most entries in one menu reply.
    public static let maxMenuEntries = 4096

    /// Deepest nesting of submenus.
    public static let maxMenuLevel = 16

    /// Bytes before every body: length (`UInt32`) and type (`UInt8`).
    public static let headerBytes = 5

    /// `text` cut to fit `maxStringBytes` UTF-8 bytes. Senders apply it to
    /// strings from other apps (titles, names, menu items), so one long
    /// string can't make a whole message fail to encode.
    ///
    /// Returns `text` unchanged when it fits; otherwise its longest prefix
    /// of whole `Character`s that fits. A character is never split, so the
    /// result may fall short of the limit, and is empty when the first
    /// character alone is too long.
    ///
    /// It only bounds length and does no sanitising: text from another app
    /// still goes through `TerminalText.fitted(_:toCells:)` before display.
    /// It bounds the string's UTF-8 bytes, not its size in a JSON body,
    /// where escaping can make a control character 6 bytes (`\u001b`).
    public static func clampedForWire(_ text: String) -> String {
        guard text.utf8.count > maxStringBytes else {
            return text
        }

        var bytes = 0
        let kept = text.prefix { character in
            bytes += character.utf8.count
            return bytes <= maxStringBytes
        }
        return String(kept)
    }

    // The largest length a message of `type` may declare (type byte and
    // body). The encoder and decoder both enforce it.
    static func maxLength(for type: MessageType) -> Int {
        type == .frame ? maxFrameBytes : maxControlBytes
    }

    // Throws `.malformed(type)` when `text` is longer than `maxStringBytes`
    // UTF-8 bytes.
    static func checkLength(_ text: String, _ type: MessageType) throws(WireError) {
        guard text.utf8.count <= maxStringBytes else {
            throw .malformed(type)
        }
    }
}
