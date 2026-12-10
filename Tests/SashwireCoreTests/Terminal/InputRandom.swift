import Foundation
import Testing

@testable import SashwireCore

// Valid terminal input of every kind the parser reads, from a fixed seed,
// with the events it stands for. The events come from the choices made
// here, by the protocols' rules, not from the parser, so a parse can be
// checked against them.

/// Bytes a terminal could send, and the events they stand for.
struct ValidInput {
    let bytes: [UInt8]
    let events: [TerminalInput]

    /// Whether the input ends only when its time runs out, at `flush()`:
    /// a lone ESC, or ESC and an introducer.
    let needsFlush: Bool

    init(_ bytes: [UInt8], _ events: [TerminalInput], needsFlush: Bool = false) {
        self.bytes = bytes
        self.events = events
        self.needsFlush = needsFlush
    }
}

/// A kind of input the parser reads, and a maker of random valid input of
/// that kind.
struct InputKind: Sendable, CustomTestStringConvertible {
    let name: String
    let make: @Sendable (inout InputRandom) -> ValidInput

    var testDescription: String {
        name
    }

    /// A number from the name, to vary each kind's seeds.
    var salt: UInt64 {
        name.utf8.reduce(0) { $0 &* 31 &+ UInt64($1) }
    }

    /// Every kind: keys, pointer input, pastes, replies, and sequences the
    /// parser frames but drops.
    static let all = [
        InputKind(name: "typed character") { $0.typed() },
        InputKind(name: "control byte") { $0.control() },
        InputKind(name: "key with alt") { $0.alt() },
        InputKind(name: "timed-out ESC") { $0.timedOut() },
        InputKind(name: "legacy CSI key") { $0.legacyKey() },
        InputKind(name: "SS3 key") { $0.ss3Key() },
        InputKind(name: "Kitty key") { $0.kittyKey() },
        InputKind(name: "SGR mouse report") { $0.mouse() },
        InputKind(name: "focus change") { $0.focus() },
        InputKind(name: "bracketed paste") { $0.paste() },
        InputKind(name: "graphics reply") { $0.graphicsReply() },
        InputKind(name: "DA1 reply") { $0.deviceAttributes() },
        InputKind(name: "status report") { $0.statusReport() },
        InputKind(name: "cell size reply") { $0.cellSize() },
        InputKind(name: "keyboard flags reply") { $0.keyboardFlags() },
        InputKind(name: "mode report") { $0.modeReport() },
        InputKind(name: "ignored sequence") { $0.ignored() },
    ]
}

/// Random draws for the terminal input suites, from a fixed seed: a
/// failing case prints its seed, and `InputRandom(seed:)` with that seed
/// replays it alone. Its makers of valid and changed input are in this
/// folder; the draws are `SeededRandom`'s, in Support.
struct InputRandom: SeededRandom {
    /// ESC, which opens every sequence.
    static let escapeByte: UInt8 = 0x1B

    static let printableASCII = (UInt8(0x20)...0x7E).map(Unicode.Scalar.init)

    /// The modifiers a key can be, in Kitty's left and right key order.
    static let heldModifiers: [KeyModifiers] = [.shift, .control, .alt, .superKey, .hyper, .meta]

    private var generator: SplitMix64

    init(seed: UInt64) {
        generator = SplitMix64(seed: seed)
    }

    mutating func next() -> UInt64 {
        generator.next()
    }

    /// ESC, then `[` and `text`: a whole CSI when `text` ends with its final.
    static func csi(_ text: String) -> [UInt8] {
        [escapeByte] + Array("[\(text)".utf8)
    }
}

// MARK: - Keys

extension InputRandom {
    // Printable ASCII or a UTF-8 character: a tap that types it.
    mutating func typed() -> ValidInput {
        let scalar = chance(50) ? element(Self.printableASCII) : character()
        let text = String(scalar)
        return ValidInput(Array(text.utf8), [tap(.character(scalar), text: text)])
    }

    // A C0 control byte or DEL: a key with ctrl, or a named key.
    mutating func control() -> ValidInput {
        let (byte, key) = element(controlKeys)
        return ValidInput([byte], [.key(key)])
    }

    // ESC and a key byte or character: that key with alt, typing nothing.
    // ESC and Ctrl-C is Ctrl-C alone.
    mutating func alt() -> ValidInput {
        switch int(in: 1...4) {
        case 1:
            let scalar = element(Self.printableASCII.filter { !introducers.contains($0) })
            return ValidInput(
                [Self.escapeByte] + Array(String(scalar).utf8), [tap(.character(scalar), .alt)])
        case 2:
            let (byte, key) = element(controlKeys.filter { $0.byte != endOfText })
            let event = KeyPress(
                key: key.key, modifiers: key.modifiers.union(.alt), action: .tap, text: "")
            return ValidInput([Self.escapeByte, byte], [.key(event)])
        case 3:
            let scalar = character()
            return ValidInput(
                [Self.escapeByte] + Array(String(scalar).utf8), [tap(.character(scalar), .alt)])
        default:
            return ValidInput([Self.escapeByte, endOfText], [tap(.character("c"), .control)])
        }
    }

    // What ends only when its time runs out: a lone ESC is Escape, ESC
    // and an introducer is that byte with alt, and ESC ESC is Escape twice.
    mutating func timedOut() -> ValidInput {
        switch int(in: 1...3) {
        case 1:
            return ValidInput([Self.escapeByte], [escapeTap], needsFlush: true)
        case 2:
            let introducer = element(introducers)
            let bytes = [Self.escapeByte, UInt8(ascii: introducer)]
            return ValidInput(bytes, [tap(.character(introducer), .alt)], needsFlush: true)
        default:
            return ValidInput(
                [Self.escapeByte, Self.escapeByte], [escapeTap, escapeTap], needsFlush: true)
        }
    }

    // `CSI [1][;<mods>[:<event>]] <letter>`, `CSI <n>[;<mods>[:<event>]] ~`
    // or `CSI Z`, Shift-Tab.
    mutating func legacyKey() -> ValidInput {
        let state = keyState()
        let modifierField = state.field.map { ";" + $0 } ?? ""
        switch int(in: 1...3) {
        case 1:
            let (final, key) = element(letterKeys)
            let number = chance(50) ? "" : "1"
            return ValidInput(Self.csi(number + modifierField + final), [state.event(key)])
        case 2:
            let (number, key) = element(tildeKeys)
            return ValidInput(Self.csi("\(number)\(modifierField)~"), [state.event(key)])
        default:
            return ValidInput(Self.csi("Z"), [tap(.named(.tab), .shift)])
        }
    }

    // `ESC O <final>`: a tap of an arrow, Home, End or F1 to F4.
    mutating func ss3Key() -> ValidInput {
        let (final, key) = element(letterKeys + [("R", .function(3))])
        return ValidInput([Self.escapeByte] + Array("O\(final)".utf8), [tap(key)])
    }

    // `CSI <code>[:<alternates>] [; [<mods>][:<event>] [; <text>]] u`.
    mutating func kittyKey() -> ValidInput {
        let (code, key) = kittyCode()
        let state = keyState()
        let text = chance(40) ? array(1...6) { $0.textScalar() } : []
        var parameters = String(code) + alternates()
        if state.field != nil || !text.isEmpty {
            parameters += ";" + (state.field ?? "")
        }
        if !text.isEmpty {
            parameters += ";" + text.map { String($0.value) }.joined(separator: ":")
        }
        let typed = String(String.UnicodeScalarView(text))
        return ValidInput(Self.csi(parameters + "u"), [state.event(key, text: typed)])
    }

    // A modifier field, `[<mods>][:<event>]`, or none, and what it means.
    // Modifiers on the wire are 1 + their bits; empty is none.
    private mutating func keyState() -> KeyState {
        guard chance(70) else {
            return KeyState(field: nil, modifiers: [], action: .press)
        }

        let bits: UInt8 = integer()
        let modifiers = bits == 0 && chance(30) ? "" : String(Int(bits) + 1)
        let (event, action) = element(eventFields)
        return KeyState(
            field: modifiers + event, modifiers: KeyModifiers(rawValue: bits), action: action)
    }

    // A Kitty key code and its key: a character's code, a functional key
    // from Kitty's table, or a private-use code Sashwire doesn't map.
    private mutating func kittyCode() -> (code: Int, key: TerminalKey) {
        switch int(in: 1...3) {
        case 1:
            let scalar = textScalar()
            return (Int(scalar.value), .character(scalar))
        case 2:
            return element(kittyFunctionalKeys)
        default:
            let code = int(in: element(unmappedCodes))
            return (code, .unmapped(UInt32(code)))
        }
    }

    // Kitty's shifted and base-layout keys, which the parser checks and
    // ignores: none, or one or two numbers or empty sub-fields.
    private mutating func alternates() -> String {
        guard chance(30) else {
            return ""
        }

        let keys = array(1...2) { $0.chance(70) ? String($0.int(in: 1...0x10_FFFF)) : "" }
        return keys.map { ":" + $0 }.joined()
    }

    // A character a key can type: printable ASCII or one from beyond.
    mutating func textScalar() -> Unicode.Scalar {
        chance(50) ? element(Self.printableASCII) : character()
    }

    // A scalar from U+00A0 up that is neither a control nor private use.
    mutating func character() -> Unicode.Scalar {
        let range = element(characterRanges)
        return Unicode.Scalar(UInt32(int(in: range))) ?? "\u{A0}"
    }
}

/// A key's modifier field, if it has one, and what it means.
private struct KeyState {
    let field: String?
    let modifiers: KeyModifiers
    let action: KeyAction

    func event(_ key: TerminalKey, text: String = "") -> TerminalInput {
        .key(KeyPress(key: key, modifiers: modifiers, action: action, text: text))
    }
}

/// A tap of `key`, as plain bytes and SS3 report one.
private func tap(_ key: TerminalKey, _ modifiers: KeyModifiers = [], text: String = "")
    -> TerminalInput
{
    .key(KeyPress(key: key, modifiers: modifiers, action: .tap, text: text))
}

private let endOfText: UInt8 = 0x03

private let escapeTap = tap(.named(.escape))

/// Bytes after ESC that open a sequence: CSI, SS3, DCS, APC and OSC.
private let introducers: [Unicode.Scalar] = ["[", "O", "P", "_", "]"]

/// Characters from U+00A0 up, skipping surrogates and private use.
private let characterRanges = [0xA0...0xD7FF, 0xF900...0xFFFD, 0x1_0000...0xE_FFFF]

/// C0 bytes and DEL, and the keys a terminal sends them for: Ctrl and a
/// letter or punctuation, or Tab, Return and Backspace. ESC isn't one: it
/// opens sequences.
private let controlKeys: [(byte: UInt8, key: KeyPress)] =
    [
        (0x00, KeyPress(key: .character(" "), modifiers: .control, action: .tap, text: "")),
        (0x09, KeyPress(key: .named(.tab), modifiers: [], action: .tap, text: "")),
        (0x0D, KeyPress(key: .named(.enter), modifiers: [], action: .tap, text: "")),
        (0x7F, KeyPress(key: .named(.backspace), modifiers: [], action: .tap, text: "")),
    ]
    + (UInt8(0x01)...0x1A).filter { $0 != 0x09 && $0 != 0x0D }.map { byte in
        let letter = Unicode.Scalar(byte + 0x60)
        return (
            byte, KeyPress(key: .character(letter), modifiers: .control, action: .tap, text: "")
        )
    }
    + zip(UInt8(0x1C)...0x1F, ["\\", "]", "6", "/"] as [Unicode.Scalar]).map { byte, scalar in
        (byte, KeyPress(key: .character(scalar), modifiers: .control, action: .tap, text: ""))
    }

/// Event-type sub-fields and the actions they give; none is a press.
private let eventFields: [(field: String, action: KeyAction)] = [
    ("", .press), (":1", .press), (":2", .repeated), (":3", .release),
]

/// Finals of `CSI [1;<mods>] <final>` and SS3 keys, and their keys.
private let letterKeys: [(final: String, key: TerminalKey)] = [
    ("A", .named(.up)), ("B", .named(.down)), ("C", .named(.right)), ("D", .named(.left)),
    ("H", .named(.home)), ("F", .named(.end)), ("P", .function(1)), ("Q", .function(2)),
    ("S", .function(4)),
]

/// `CSI <n> ~` numbers and their keys: the editing keys, then F1 to F20
/// at VT220's numbers.
private let tildeKeys: [(number: Int, key: TerminalKey)] =
    [
        (1, .named(.home)), (2, .named(.insert)), (3, .named(.delete)), (4, .named(.end)),
        (5, .named(.pageUp)), (6, .named(.pageDown)), (7, .named(.home)), (8, .named(.end)),
    ]
    + zip(
        [11, 12, 13, 14, 15, 17, 18, 19, 20, 21, 23, 24, 25, 26, 28, 29, 31, 32, 33, 34], 1...
    ).map { ($0, .function($1)) }

/// Kitty's functional key codes and their keys, from the Kitty keyboard
/// protocol's table.
private let kittyFunctionalKeys: [(code: Int, key: TerminalKey)] =
    [(9, .named(.tab)), (13, .named(.enter)), (27, .named(.escape)), (127, .named(.backspace))]
    + zip(57_376...57_398, 13...).map { ($0, .function($1)) }
    + zip(57_399..., "0123456789./*-+".unicodeScalars).map { ($0, .character($1)) }
    + [(57_414, .named(.enter)), (57_415, .character("=")), (57_416, .character(","))]
    + zip(57_417..., keypadNavigation).map { ($0, .named($1)) }
    + zip(57_441..., InputRandom.heldModifiers).map { ($0, .modifier($1)) }
    + zip(57_447..., InputRandom.heldModifiers).map { ($0, .modifier($1)) }

private let keypadNavigation: [NamedKey] = [
    .left, .right, .up, .down, .pageUp, .pageDown, .home, .end, .insert, .delete,
]

/// Private-use codes outside Kitty's table: Caps Lock, media keys and
/// the like, and the supplementary planes.
private let unmappedCodes = [
    57_344...57_375, 57_427...57_440, 57_453...63_743, 0xF_0000...0xF_FFFD,
    0x10_0000...0x10_FFFD,
]
