// Decoding keys: plain bytes and UTF-8, ESC + byte, legacy CSI and SS3
// keys, and the Kitty keyboard protocol's CSI u. The parser frames the
// bytes; these decide which key they are.
extension TerminalInputParser {
    /// Escape, from a lone ESC or ESC ESC.
    static let escapeTap = KeyPress(key: .named(.escape), modifiers: [], action: .tap, text: "")

    /// UTF-8 continuation bytes.
    static let utf8Continuation: ClosedRange<UInt8> = 0x80...0xBF

    /// Lead bytes of 2-, 3- and 4-byte UTF-8 characters. `0xC0`, `0xC1` and
    /// `0xF5` up only start overlong or out-of-range ones.
    private static let utf8Leads: [(leads: ClosedRange<UInt8>, length: Int)] = [
        (0xC2...0xDF, 2), (0xE0...0xEF, 3), (0xF0...0xF4, 4),
    ]

    private static let null: UInt8 = 0x00
    private static let tab: UInt8 = 0x09
    private static let carriageReturn: UInt8 = 0x0D
    private static let delete: UInt8 = 0x7F

    /// Ctrl-A to Ctrl-Z. Tab (Ctrl-I) and Return (Ctrl-M) are matched
    /// first, as themselves.
    private static let controlLetters: ClosedRange<UInt8> = 0x01...0x1A

    /// Added to a Ctrl-letter byte to give its letter: `0x01` is `a`.
    private static let controlLetterOffset: UInt8 = 0x60

    /// Ctrl + `\`, `]`, `6` and `/`, in the order of their bytes.
    private static let controlPunctuation: ClosedRange<UInt8> = 0x1C...0x1F
    private static let controlPunctuationKeys: [Unicode.Scalar] = ["\\", "]", "6", "/"]

    /// `CSI Z`: Shift-Tab.
    private static let backTabFinal = UInt8(ascii: "Z")

    private static let subFieldSeparator = UInt8(ascii: ":")

    /// Most `;` fields in a key's parameters: Kitty's code, modifiers and
    /// text.
    private static let maxFields = 3

    /// Most `:` sub-fields in Kitty's code field: the code, then the
    /// shifted and base-layout keys. Text takes any number of code points,
    /// bounded only by `maxSequenceBytes`.
    private static let maxCodeSubFields = 3

    /// Legacy keys have a number and modifiers, no text.
    private static let maxLegacyFields = 2

    /// A modifier field is the modifiers and an optional event type.
    private static let maxModifierSubFields = 2

    /// Modifiers on the wire are 1 + their bits.
    private static let modifierValues = 1...256

    /// Kitty's event types.
    private static let eventActions: [Int: KeyAction] = [1: .press, 2: .repeated, 3: .release]

    /// The key number letter keys may carry, `CSI 1 ; <mods> A`.
    private static let letterKeyNumber = 1

    /// Keys named by the final byte of `CSI [1;<mods>] <final>` and of SS3.
    private static let letterKeys: [UInt8: TerminalKey] = [
        UInt8(ascii: "A"): .named(.up), UInt8(ascii: "B"): .named(.down),
        UInt8(ascii: "C"): .named(.right), UInt8(ascii: "D"): .named(.left),
        UInt8(ascii: "H"): .named(.home), UInt8(ascii: "F"): .named(.end),
        UInt8(ascii: "P"): .function(1), UInt8(ascii: "Q"): .function(2),
        UInt8(ascii: "S"): .function(4),
    ]

    /// `ESC O R` is F3. `CSI R` isn't: it ends a cursor position report.
    private static let ss3OnlyKeys: [UInt8: TerminalKey] = [UInt8(ascii: "R"): .function(3)]

    /// `CSI <n> ~` numbers of F1 to F20, in order; the gaps are VT220's.
    private static let tildeFunctionNumbers = [
        11, 12, 13, 14, 15, 17, 18, 19, 20, 21, 23, 24, 25, 26, 28, 29, 31, 32, 33, 34,
    ]

    /// Keys by their `CSI <n> ~` number: the editing keys, then F1 to F20
    /// from `tildeFunctionNumbers`.
    private static let tildeKeys: [Int: TerminalKey] = [
        1: .named(.home), 2: .named(.insert), 3: .named(.delete), 4: .named(.end),
        5: .named(.pageUp), 6: .named(.pageDown), 7: .named(.home), 8: .named(.end),
    ].merging(zip(tildeFunctionNumbers, 1...).map { ($0, .function($1)) }) { first, _ in first }

    /// Private-use code points: the Basic Multilingual Plane's, U+E000 to
    /// U+F8FF (57344 to 63743), where Kitty puts its functional keys, and
    /// the two supplementary planes'. Codes here not in `kittyKeys` (Caps
    /// Lock, media keys and the like) are `.unmapped`.
    private static let privateUse: [ClosedRange<UInt32>] = [
        0xE000...0xF8FF, 0xF_0000...0xF_FFFD, 0x10_0000...0x10_FFFD,
    ]

    /// Kitty's F13 to F35.
    private static let kittyFunctionCodes = 57_376...57_398
    private static let kittyFirstFunction = 13

    /// Kitty's keypad 0 to 9.
    private static let kittyKeypadDigitCodes = 57_399...57_408

    /// Kitty's keypad navigation keys, in code order from 57417.
    private static let kittyKeypadNavigationStart = 57_417
    private static let kittyKeypadNavigation: [NamedKey] = [
        .left, .right, .up, .down, .pageUp, .pageDown, .home, .end, .insert, .delete,
    ]

    /// Kitty's left modifier keys from 57441, then the right ones from
    /// 57447, each run in this order.
    private static let kittyLeftModifierStart = 57_441
    private static let kittyRightModifierStart = 57_447
    private static let kittyModifierKeys: [KeyModifiers] = [
        .shift, .control, .alt, .superKey, .hyper, .meta,
    ]

    /// Kitty codes whose key isn't the character with that code.
    private static let kittyKeys = kittyKeyTable()

    /// A key's modifiers and what it did, from its `[<mods>][:<event>]`
    /// field.
    private struct KeyState {
        let modifiers: KeyModifiers
        let action: KeyAction

        /// No modifier field: a press without modifiers.
        static let plainPress = KeyState(modifiers: [], action: .press)

        /// An event of `key` with these modifiers and action: a press, a
        /// repeat or a release.
        func event(_ key: TerminalKey, text: String = "") -> KeyPress {
            KeyPress(key: key, modifiers: modifiers, action: action, text: text)
        }
    }

    /// How many bytes a UTF-8 character starting with `lead` has; `nil`
    /// if `lead` can't start a multi-byte one.
    static func utf8Length(lead: UInt8) -> Int? {
        utf8Leads.first { $0.leads.contains(lead) }?.length
    }

    /// The key a byte outside any sequence is, as a tap with `extra` held;
    /// `nil` if it is none. Printable ASCII types itself unless alt is
    /// held; control bytes are keys with ctrl.
    static func key(byte: UInt8, adding extra: KeyModifiers) -> KeyPress? {
        if Byte.printable.contains(byte) {
            return typed(Unicode.Scalar(byte), adding: extra)
        }
        guard let (key, modifiers) = controlKey(byte) else {
            return nil
        }
        return KeyPress(key: key, modifiers: modifiers.union(extra), action: .tap, text: "")
    }

    /// The key a whole UTF-8 character is, as a tap with `extra` held;
    /// `nil` if the bytes aren't valid UTF-8 (overlong, a surrogate, past
    /// U+10FFFF) or are a control character.
    static func key(utf8 bytes: [UInt8], adding extra: KeyModifiers) -> KeyPress? {
        guard let text = String(validating: bytes, as: UTF8.self),
            let scalar = text.unicodeScalars.first, !ControlCharacters.contains(scalar)
        else {
            return nil
        }
        return typed(scalar, adding: extra)
    }

    /// The key a finished CSI with `parameters` and `final` is, if any.
    static func key(csi parameters: [UInt8], final: UInt8) -> KeyPress? {
        switch final {
        case Byte.kittyKeyFinal:
            return kittyKey(parameters)
        case Byte.tildeFinal:
            return tildeKey(parameters)
        case backTabFinal:
            return parameters.isEmpty ? tap(.named(.tab), .shift) : nil
        default:
            return letterKey(parameters, final: final)
        }
    }

    /// The key `ESC O <final>` is, as a tap.
    static func key(ss3 final: UInt8) -> KeyPress? {
        guard let key = letterKeys[final] ?? ss3OnlyKeys[final] else {
            return nil
        }
        return tap(key, [])
    }

    /// A tap of `scalar`'s key. It types `scalar`, unless alt is held: an
    /// ESC-prefixed key has no text.
    private static func typed(_ scalar: Unicode.Scalar, adding extra: KeyModifiers) -> KeyPress {
        let text = extra.contains(.alt) ? "" : String(scalar)
        return KeyPress(key: .character(scalar), modifiers: extra, action: .tap, text: text)
    }

    private static func tap(_ key: TerminalKey, _ modifiers: KeyModifiers) -> KeyPress {
        KeyPress(key: key, modifiers: modifiers, action: .tap, text: "")
    }

    /// The key and modifiers of a C0 control byte or DEL. ESC isn't one:
    /// it opens sequences.
    private static func controlKey(_ byte: UInt8) -> (TerminalKey, KeyModifiers)? {
        switch byte {
        case tab:
            return (.named(.tab), [])
        case carriageReturn:
            return (.named(.enter), [])
        case delete:
            return (.named(.backspace), [])
        case null:
            return (.character(" "), .control)
        case controlLetters:
            return (.character(Unicode.Scalar(byte + controlLetterOffset)), .control)
        case controlPunctuation:
            let index = Int(byte - controlPunctuation.lowerBound)
            return (.character(controlPunctuationKeys[index]), .control)
        default:
            return nil
        }
    }

    /// `CSI [1[;<mods>[:<event>]]] <final>`: arrows, Home, End, F1, F2, F4.
    private static func letterKey(_ parameters: [UInt8], final: UInt8) -> KeyPress? {
        guard let key = letterKeys[final], let legacy = legacyKey(parameters),
            legacy.number == nil || legacy.number == letterKeyNumber
        else {
            return nil
        }
        return legacy.state.event(key)
    }

    /// `CSI <n>[;<mods>[:<event>]] ~`: Insert, Delete, Home, End, Page Up,
    /// Page Down and F1 to F20.
    private static func tildeKey(_ parameters: [UInt8]) -> KeyPress? {
        guard let legacy = legacyKey(parameters), let number = legacy.number,
            let key = tildeKeys[number]
        else {
            return nil
        }
        return legacy.state.event(key)
    }

    /// `[<n>][;[<mods>][:<event>]]`: the number, `nil` when empty, and the
    /// key's state.
    private static func legacyKey(_ parameters: [UInt8]) -> (number: Int?, state: KeyState)? {
        guard let fields = fields(parameters), fields.count <= maxLegacyFields,
            let numberField = fields.first, numberField.count == 1, let digits = numberField.first,
            let state = keyState(fields.dropFirst().first)
        else {
            return nil
        }
        if digits.isEmpty {
            return (nil, state)
        }
        guard let number = decimal(digits) else {
            return nil
        }
        return (number, state)
    }

    /// `CSI <code>[:<alternates>] [; [<mods>][:<event>] [; <text>]] u`.
    /// The alternate keys, at most two, must be numbers or empty, and are
    /// ignored.
    private static func kittyKey(_ parameters: [UInt8]) -> KeyPress? {
        guard let fields = fields(parameters), let codeField = fields.first,
            codeField.count <= maxCodeSubFields, let code = codeField.first.flatMap(decimal),
            codeField.dropFirst().allSatisfy({ $0.isEmpty || decimal($0) != nil }),
            let key = key(kittyCode: code), let state = keyState(fields.dropFirst().first)
        else {
            return nil
        }
        return state.event(key, text: fields.dropFirst(2).first.map(text) ?? "")
    }

    /// The key a Kitty key code names: one from `kittyKeys`, `.unmapped`
    /// for other private-use codes, or else the character with that code.
    /// `nil` for controls and for codes that aren't Unicode scalars.
    private static func key(kittyCode code: Int) -> TerminalKey? {
        if let key = kittyKeys[code] {
            return key
        }
        guard let value = UInt32(exactly: code), let scalar = Unicode.Scalar(value) else {
            return nil
        }
        if privateUse.contains(where: { $0.contains(value) }) {
            return .unmapped(value)
        }
        return ControlCharacters.contains(scalar) ? nil : .character(scalar)
    }

    /// Text sent with a Kitty key: code points separated by `:`. Empty if
    /// any isn't a Unicode scalar or is a control character.
    private static func text(_ field: [ArraySlice<UInt8>]) -> String {
        var scalars = String.UnicodeScalarView()
        for digits in field {
            guard let value = decimal(digits).flatMap(UInt32.init(exactly:)),
                let scalar = Unicode.Scalar(value), !ControlCharacters.contains(scalar)
            else {
                return ""
            }
            scalars.append(scalar)
        }
        return String(scalars)
    }

    /// `[<mods>][:<event>]`: empty modifiers are none, and no event type is
    /// a press. A missing field is a plain press.
    private static func keyState(_ field: [ArraySlice<UInt8>]?) -> KeyState? {
        guard let field else {
            return .plainPress
        }
        guard field.count <= maxModifierSubFields, let digits = field.first,
            let value = digits.isEmpty ? modifierValues.lowerBound : decimal(digits),
            modifierValues.contains(value)
        else {
            return nil
        }
        let modifiers = KeyModifiers(rawValue: UInt8(value - modifierValues.lowerBound))
        guard let eventDigits = field.dropFirst().first else {
            return KeyState(modifiers: modifiers, action: .press)
        }
        guard let event = decimal(eventDigits), let action = eventActions[event] else {
            return nil
        }
        return KeyState(modifiers: modifiers, action: action)
    }

    /// `parameters` split at `;` into fields and at `:` into sub-fields,
    /// keeping empty ones; `nil` past `maxFields`. Each field's own rule
    /// limits its sub-fields.
    private static func fields(_ parameters: [UInt8]) -> [[ArraySlice<UInt8>]]? {
        let fields = parameters.split(separator: Byte.semicolon, omittingEmptySubsequences: false)
        guard fields.count <= maxFields else {
            return nil
        }
        return fields.map {
            $0.split(separator: subFieldSeparator, omittingEmptySubsequences: false)
        }
    }

    private static func kittyKeyTable() -> [Int: TerminalKey] {
        var keys: [Int: TerminalKey] = [
            9: .named(.tab), 13: .named(.enter), 27: .named(.escape), 127: .named(.backspace),
            57_409: .character("."), 57_410: .character("/"), 57_411: .character("*"),
            57_412: .character("-"), 57_413: .character("+"), 57_414: .named(.enter),
            57_415: .character("="), 57_416: .character(","),
        ]
        for (code, number) in zip(kittyFunctionCodes, kittyFirstFunction...) {
            keys[code] = .function(number)
        }
        for (code, digit) in zip(kittyKeypadDigitCodes, "0123456789".unicodeScalars) {
            keys[code] = .character(digit)
        }
        for (code, name) in zip(kittyKeypadNavigationStart..., kittyKeypadNavigation) {
            keys[code] = .named(name)
        }
        for start in [kittyLeftModifierStart, kittyRightModifierStart] {
            for (code, modifier) in zip(start..., kittyModifierKeys) {
                keys[code] = .modifier(modifier)
            }
        }
        return keys
    }
}
