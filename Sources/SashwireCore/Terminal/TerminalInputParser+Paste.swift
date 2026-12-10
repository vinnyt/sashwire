// Bracketed paste: from `CSI 200 ~` every byte is text, never a key or a
// command, until `ESC [ 2 0 1 ~`. Control bytes and escape sequences in a
// paste stay text; what to type is the CLI's choice. Invalid UTF-8 is
// U+FFFD, never dropped, so the bytes either side of it can't join into
// the end marker as text.
extension TerminalInputParser {
    /// The parameters of `CSI 200 ~`, which starts a paste.
    private static let pasteStartNumber = Array("200".utf8)

    /// Whether a paste goes on after a byte.
    enum PasteProgress {
        /// More text may follow.
        case open

        /// The end marker arrived.
        case ended
    }

    /// `.paste(.started)` for `CSI 200 ~`; `nil` for anything else.
    static func pasteStart(csi parameters: [UInt8], final: UInt8) -> TerminalInput? {
        guard final == Byte.tildeFinal, parameters == pasteStartNumber else {
            return nil
        }
        return .paste(.started)
    }

    /// An open paste's text, read a byte at a time. Between reads it holds
    /// at most the start of the end marker and the start of a UTF-8
    /// character; decoded text waits only until it is taken.
    struct PasteReader: Sendable {
        /// `ESC [ 2 0 1 ~`, which ends a paste. Only its first byte is ESC.
        private static let endMarker = Array("\u{1B}[201~".utf8)

        /// What invalid UTF-8 becomes in the text.
        private static let replacement: Unicode.Scalar = "\u{FFFD}"

        /// Text decoded since it was last taken.
        private var text = String.UnicodeScalarView()

        /// The start of a UTF-8 character `characterLength` bytes long.
        private var character: [UInt8] = []
        private var characterLength = 0

        /// How many bytes of `endMarker` the latest bytes match.
        private var matched = 0

        /// Bytes held back: the start of the end marker and of a character.
        var heldByteCount: Int {
            character.count + matched
        }

        /// Reads `byte`. When it completes the end marker, appends the text
        /// left and the end to `inputs`; the reader is then empty.
        mutating func read(_ byte: UInt8, into inputs: inout [TerminalInput]) -> PasteProgress {
            if byte == Self.endMarker[matched] {
                matched += 1
                guard matched == Self.endMarker.count else {
                    return .open
                }
                matched = 0
                end(into: &inputs)
                return .ended
            }
            // Not the end marker after all: what matched is text, and an
            // ESC may start the marker again.
            releaseMatched()
            if byte == Self.endMarker[0] {
                matched = 1
            } else {
                decode(byte)
            }
            return .open
        }

        /// Appends the text decoded so far, if there is any.
        mutating func takeText(into inputs: inout [TerminalInput]) {
            guard !text.isEmpty else {
                return
            }
            inputs.append(.paste(.text(String(text))))
            text.removeAll()
        }

        /// The text left and the end, as the paste times out: what matched
        /// the end marker is text, and a cut-off character is U+FFFD. The
        /// reader is then empty.
        mutating func timeOut() -> [TerminalInput] {
            releaseMatched()
            var inputs: [TerminalInput] = []
            end(into: &inputs)
            return inputs
        }

        private mutating func end(into inputs: inout [TerminalInput]) {
            cutCharacterOff()
            takeText(into: &inputs)
            inputs.append(.paste(.ended))
        }

        /// Decodes the bytes that matched the end marker, as text.
        private mutating func releaseMatched() {
            let held = Self.endMarker.prefix(matched)
            matched = 0
            for byte in held {
                decode(byte)
            }
        }

        /// Adds `byte` to the text. A byte that can't continue a started
        /// character cuts it off, and a byte that can't start or continue
        /// a character is U+FFFD.
        ///
        /// Text never holds the end marker because `read` matches it on
        /// raw bytes before decoding, and this keeps each ASCII byte as
        /// itself and turns every non-ASCII byte into a non-ASCII scalar.
        private mutating func decode(_ byte: UInt8) {
            if !character.isEmpty, TerminalInputParser.utf8Continuation.contains(byte) {
                character.append(byte)
                if character.count == characterLength {
                    finishCharacter()
                }
                return
            }
            cutCharacterOff()
            if let length = TerminalInputParser.utf8Length(lead: byte) {
                character.append(byte)
                characterLength = length
            } else if UTF8.isASCII(byte) {
                text.append(Unicode.Scalar(byte))
            } else {
                text.append(Self.replacement)
            }
        }

        /// Adds the whole character to the text if it is valid UTF-8, or
        /// U+FFFD if it is overlong, a surrogate or past U+10FFFF.
        private mutating func finishCharacter() {
            if let decoded = String(validating: character, as: UTF8.self) {
                text.append(contentsOf: decoded.unicodeScalars)
            } else {
                text.append(Self.replacement)
            }
            character.removeAll()
        }

        /// Adds U+FFFD for a started character that won't be finished.
        private mutating func cutCharacterOff() {
            guard !character.isEmpty else {
                return
            }
            text.append(Self.replacement)
            character.removeAll()
        }
    }
}
