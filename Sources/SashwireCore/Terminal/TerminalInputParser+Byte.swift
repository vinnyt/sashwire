// The bytes the parser frames sequences by, and the numbers in them.
extension TerminalInputParser {
    /// Most digits in a number. Nine always fit `Int` and `UInt32`.
    private static let maxDigits = 9

    /// The value of 1 to 9 ASCII digits; `nil` for anything else, even `+`
    /// or an empty field.
    static func decimal(_ digits: some Collection<UInt8>) -> Int? {
        guard (1...maxDigits).contains(digits.count), digits.allSatisfy(Byte.digits.contains)
        else {
            return nil
        }
        return digits.reduce(0) { $0 * 10 + Int($1 - Byte.zero) }
    }

    /// Bytes the parser acts on.
    enum Byte {
        /// ETX, sent by Ctrl-C: ends any escape sequence, even a lone ESC.
        static let endOfText: UInt8 = 0x03

        /// BEL: also ends an OSC.
        static let bell: UInt8 = 0x07

        /// CAN: ends a sequence past its introducer.
        static let cancel: UInt8 = 0x18

        /// SUB: ends a sequence past its introducer.
        static let substitute: UInt8 = 0x1A

        static let escape: UInt8 = 0x1B

        /// Bytes that end a sequence past its introducer.
        static let aborts: [UInt8] = [endOfText, cancel, substitute]

        static let csiIntroducer = UInt8(ascii: "[")
        static let ss3Introducer = UInt8(ascii: "O")
        static let apcIntroducer = UInt8(ascii: "_")
        static let oscIntroducer = UInt8(ascii: "]")
        static let dcsIntroducer = UInt8(ascii: "P")

        /// `\` after ESC makes ST, the string terminator.
        static let stringTerminatorFinal = UInt8(ascii: "\\")

        /// CSI parameter and intermediate bytes.
        static let csiParameter: ClosedRange<UInt8> = 0x20...0x3F

        /// Bytes that end a CSI or an SS3.
        static let sequenceFinal: ClosedRange<UInt8> = 0x40...0x7E

        /// Ends legacy keys, `CSI <n> ~`, and the paste markers.
        static let tildeFinal = UInt8(ascii: "~")

        /// Ends Kitty keys, `CSI … u`, and the keyboard flags reply.
        static let kittyKeyFinal = UInt8(ascii: "u")

        /// Printable ASCII, space to `~`.
        static let printable: ClosedRange<UInt8> = 0x20...0x7E

        static let zero = UInt8(ascii: "0")
        static let digits = zero...UInt8(ascii: "9")
        static let semicolon = UInt8(ascii: ";")
        static let comma = UInt8(ascii: ",")

        /// Marks private-mode parameters, as in `CSI ? … c`.
        static let privateMarker = UInt8(ascii: "?")
    }
}
