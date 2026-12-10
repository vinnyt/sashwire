import Foundation

@testable import SashwireCore

// Valid mouse reports, focus changes, pastes and replies, and sequences
// the parser frames but drops, with the events they stand for.
extension InputRandom {
    // `CSI < <code> ; <x> ; <y> M|m`. The code's low bits are the button
    // or wheel direction; 4, 8 and 16 are shift, alt and ctrl; 32 is
    // motion and 64 the wheel.
    mutating func mouse() -> ValidInput {
        let choice = mouseAction()
        var code = choice.code
        var modifiers: KeyModifiers = []
        for (bit, modifier) in modifierBits where chance(30) {
            code += bit
            modifiers.insert(modifier)
        }
        let (xField, x) = position()
        let (yField, y) = position()
        let report = MouseReport(action: choice.action, x: x, y: y, modifiers: modifiers)
        return ValidInput(Self.csi("<\(code);\(xField);\(yField)\(choice.final)"), [.mouse(report)])
    }

    // `CSI I`, focus gained, or `CSI O`, lost.
    mutating func focus() -> ValidInput {
        chance(50)
            ? ValidInput(Self.csi("I"), [.focus(.gained)])
            : ValidInput(Self.csi("O"), [.focus(.lost)])
    }

    // `CSI 200 ~`, text, `ESC [ 201 ~`. The text holds controls, ESC and
    // pieces of the end marker, but never the whole marker.
    mutating func paste() -> ValidInput {
        var text = Array(
            String(String.UnicodeScalarView(array(0...24) { $0.element(pasteScalars) })).utf8)
        while let marker = text.firstRange(of: pasteEndMarker) {
            text.removeSubrange(marker)
        }
        // Taking out ASCII-only markers leaves the bytes valid UTF-8.
        let typed = String(validating: text, as: UTF8.self) ?? ""
        let events: [TerminalInput] = typed.isEmpty ? [] : [.paste(.text(typed))]
        return ValidInput(
            Self.csi("200~") + text + pasteEndMarker, [.paste(.started)] + events + [.paste(.ended)]
        )
    }

    // `ESC _ G <keys> ; <message> ESC \`, with the image id among the keys
    // and a message of printable ASCII.
    mutating func graphicsReply() -> ValidInput {
        let id = chance(20) ? element([1, 999_999_999]) : int(in: 1...99_999)
        var keys = array(0...3) { $0.element(otherGraphicsKeys) }
        keys.insert("i=\(id)", at: int(in: 0...keys.count))
        let message = String(
            String.UnicodeScalarView(array(0...60) { $0.element(Self.printableASCII) }))
        let body = "G" + keys.joined(separator: ",") + ";" + message
        return ValidInput(
            [Self.escapeByte] + Array("_\(body)".utf8) + stringTerminator,
            [.graphicsReply(imageID: UInt32(id), message: message)])
    }

    // `CSI ? <numbers> c`: DA1, numbers separated by `;`, maybe none.
    mutating func deviceAttributes() -> ValidInput {
        let numbers = array(0...5) { String($0.int(in: 0...999)) }
        return ValidInput(Self.csi("?" + numbers.joined(separator: ";") + "c"), [.deviceAttributes])
    }

    // `CSI 0 n`: the terminal works.
    mutating func statusReport() -> ValidInput {
        ValidInput(Self.csi("0n"), [.statusReport])
    }

    // `CSI 6 ; <height> ; <width> t`, each 1 to 1024 pixels.
    mutating func cellSize() -> ValidInput {
        let height = number(in: 1...1_024)
        let width = number(in: 1...1_024)
        return ValidInput(
            Self.csi("6;\(height);\(width)t"), [.cellSize(width: width, height: height)])
    }

    // `CSI ? <flags> u`, the Kitty keyboard flags, up to 9 digits.
    mutating func keyboardFlags() -> ValidInput {
        let flags = number(in: 0...999_999_999)
        return ValidInput(Self.csi("?\(flags)u"), [.keyboardFlags(flags)])
    }

    // `CSI ? <mode> ; <setting> $ y`, a DECRPM reply.
    mutating func modeReport() -> ValidInput {
        let mode =
            chance(50)
            ? element([25, 1_004, 1_006, 1_016, 2_004, 2_026]) : number(in: 0...999_999_999)
        let setting = element(modeSettings)
        return ValidInput(
            Self.csi("?\(mode);\(setting.rawValue)$y"), [.modeReport(mode: mode, setting: setting)])
    }

    // An OSC, DCS or non-graphics APC of up to 300 printable bytes, past
    // the sequence limit at times, or a CSI that is no input: framed, and
    // dropped.
    mutating func ignored() -> ValidInput {
        let payload = array(0...300) { UInt8($0.int(in: 0x20...0x7E)) }
        switch int(in: 1...4) {
        case 1:
            let end = chance(50) ? [bell] : stringTerminator
            return ValidInput([Self.escapeByte, UInt8(ascii: "]")] + payload + end, [])
        case 2:
            return ValidInput(
                [Self.escapeByte, UInt8(ascii: "P")] + payload + stringTerminator, [])
        case 3:
            return ValidInput(Array("\u{1B}_x".utf8) + payload + stringTerminator, [])
        default:
            return ValidInput(Self.csi(element(otherSequences)), [])
        }
    }

    // A mouse report's code before modifiers, its final, and what it
    // reports. Motion may end with `m` too; a wheel never does.
    private mutating func mouseAction() -> MouseChoice {
        let button = int(in: 0...2)
        switch int(in: 1...4) {
        case 1:
            return MouseChoice(code: button, final: "M", action: .press(pointerButtons[button]))
        case 2:
            return MouseChoice(code: button, final: "m", action: .release(pointerButtons[button]))
        case 3:
            let held = chance(25) ? nil : button
            return MouseChoice(
                code: 32 + (held ?? 3), final: chance(80) ? "M" : "m",
                action: .motion(held.map { pointerButtons[$0] }))
        default:
            let way = int(in: 0...3)
            return MouseChoice(
                code: 64 + way + (chance(20) ? 32 : 0), final: "M",
                action: .wheel(wheelDirections[way]))
        }
    }

    // A position field and its value: up to 6 digits, at times with
    // leading zeros, or after a minus sign, which makes it 0.
    private mutating func position() -> (field: String, value: Int) {
        let value = number(in: 0...999_999)
        var field = String(value)
        if field.count < 6 && chance(10) {
            field = String(repeating: "0", count: int(in: 1...(6 - field.count))) + field
        }
        guard chance(10) else {
            return (field, value)
        }

        return ("-" + field, 0)
    }

    // A number in `range`: one time in five an end of it, else small.
    private mutating func number(in range: ClosedRange<Int>) -> Int {
        guard chance(80) else {
            return element([range.lowerBound, range.upperBound])
        }

        return int(in: range.lowerBound...min(range.upperBound, range.lowerBound + 2_000))
    }
}

/// A mouse report's code before modifiers, its final, and what it reports.
private struct MouseChoice {
    let code: Int
    let final: String
    let action: MouseReportAction
}

/// `ESC [ 201 ~`, which ends a paste.
private let pasteEndMarker = Array("\u{1B}[201~".utf8)

/// ST, `ESC \`, which ends a control string.
private let stringTerminator: [UInt8] = [InputRandom.escapeByte, UInt8(ascii: "\\")]

private let bell: UInt8 = 0x07

/// Buttons by their code's low bits.
private let pointerButtons: [PointerButton] = [.left, .middle, .right]

/// Wheel directions by their code's low bits.
private let wheelDirections: [WheelDirection] = [.up, .down, .left, .right]

/// Code bits of the modifiers a mouse report carries.
private let modifierBits: [(bit: Int, modifier: KeyModifiers)] = [
    (4, .shift), (8, .alt), (16, .control),
]

/// What a paste may hold: text, controls, ESC, C1 and the marker's bytes.
private let pasteScalars = Array(
    "aZ é家😀\u{301}\u{1B}[201~\u{0}\u{3}\u{7}\u{18}\u{1A}\u{7F}\u{85}\u{9B}\n\r\t".unicodeScalars)

/// Graphics keys other than the image id.
private let otherGraphicsKeys = ["a=T", "q=2", "m=1", "I=7", "p=3", "f=100", "s=10", "o=z"]

/// Every DECRPM setting.
private let modeSettings = (0..<16).compactMap(ModeSetting.init(rawValue:))

/// CSIs that are no input: a cursor position report, DA2, status
/// malfunction, a mode query, a paste end without a start, an unknown key
/// number and screen commands.
private let otherSequences = [
    "12;40R", ">1;10;0c", "3n", "5n", "?62$p", "201~", "99~", "?1049h", "2J", "1;2;3x", "?u",
]
