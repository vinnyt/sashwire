// Decoding SGR mouse reports, `CSI < b ; x ; y M|m`, and focus changes,
// `CSI I` and `CSI O`. The parser frames the bytes; these decide what they
// report.
extension TerminalInputParser {
    /// Ends an SGR report of a press, motion or the wheel.
    private static let mousePressFinal = UInt8(ascii: "M")

    /// Ends an SGR report of a button going up.
    private static let mouseReleaseFinal = UInt8(ascii: "m")

    /// Starts an SGR report's parameters.
    private static let sgrMouseMarker = UInt8(ascii: "<")

    private static let focusGainedFinal = UInt8(ascii: "I")
    private static let focusLostFinal = UInt8(ascii: "O")

    /// Marks a position left of or above the window: it counts as 0.
    private static let minus = UInt8(ascii: "-")

    /// Fields in an SGR report: button code, x, y.
    private static let mouseFields = 3

    /// Most digits in a position; more drop the report.
    private static let maxPositionDigits = 6

    /// The button code's low bits: a button or a wheel direction.
    private static let buttonBits = 0b11

    /// Code bits naming the modifiers held.
    private static let modifierBits: [(bit: Int, modifier: KeyModifiers)] = [
        (4, .shift), (8, .alt), (16, .control),
    ]

    /// The code bit of a report of motion.
    private static let motionBit = 32

    /// The code bit of a report of the wheel.
    private static let wheelBit = 64

    /// The code bit of buttons 8 and up, which Sashwire doesn't use. Codes
    /// from it up are dropped.
    private static let extendedButtonBit = 128

    /// Buttons by their low bits; 3 is none.
    private static let buttons: [PointerButton] = [.left, .middle, .right]

    /// Wheel directions by their low bits.
    private static let wheelDirections: [WheelDirection] = [.up, .down, .left, .right]

    /// The report in `CSI < b ; x ; y M|m`, if it is one Sashwire uses.
    static func mouse(csi parameters: [UInt8], final: UInt8) -> TerminalInput? {
        guard final == mousePressFinal || final == mouseReleaseFinal,
            parameters.first == sgrMouseMarker
        else {
            return nil
        }
        let fields = parameters.dropFirst()
            .split(separator: Byte.semicolon, omittingEmptySubsequences: false)
        guard fields.count == mouseFields, let code = decimal(fields[0]),
            code < extendedButtonBit, let action = mouseAction(code: code, final: final),
            let x = position(fields[1]), let y = position(fields[2])
        else {
            return nil
        }
        let modifiers = modifierBits.filter { code & $0.bit != 0 }.map(\.modifier)
        return .mouse(MouseReport(action: action, x: x, y: y, modifiers: KeyModifiers(modifiers)))
    }

    /// `CSI I` (focus gained) or `CSI O` (lost), without parameters.
    static func focus(csi parameters: [UInt8], final: UInt8) -> TerminalInput? {
        guard parameters.isEmpty else {
            return nil
        }
        switch final {
        case focusGainedFinal:
            return .focus(.gained)
        case focusLostFinal:
            return .focus(.lost)
        default:
            return nil
        }
    }

    /// What a button code reports. The wheel bit comes first, then motion;
    /// else `M` is a press and `m` a release. A wheel has no release, and
    /// only motion may have no button.
    private static func mouseAction(code: Int, final: UInt8) -> MouseReportAction? {
        let low = code & buttonBits
        let button = buttons.indices.contains(low) ? buttons[low] : nil
        if code & wheelBit != 0 {
            return final == mousePressFinal ? .wheel(wheelDirections[low]) : nil
        }
        if code & motionBit != 0 {
            return .motion(button)
        }
        guard let button else {
            return nil
        }
        return final == mousePressFinal ? .press(button) : .release(button)
    }

    /// A position: an optional `-`, which makes it 0, then 1 to
    /// `maxPositionDigits` digits.
    private static func position(_ field: ArraySlice<UInt8>) -> Int? {
        let isNegative = field.first == minus
        let digits = isNegative ? field.dropFirst() : field
        guard digits.count <= maxPositionDigits, let value = decimal(digits) else {
            return nil
        }
        return isNegative ? 0 : value
    }
}
