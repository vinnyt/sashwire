import SashwireCore

/// Turns the terminal's key events and pasted characters into wire key
/// events with Mac key codes (US key positions, from `MacKeyCode`).
///
/// Shift, alt, control and super become Shift, Option, Control and
/// Command; locks, hyper and meta are dropped. Option is a modifier, not
/// composed: `e` + alt is the E key with Option, so macOS composes the
/// accent itself. A character typed with Shift on its US key, such as `A`,
/// adds Shift.
enum KeyTranslation {
    /// Terminal modifiers and the Mac modifiers they become.
    private static let macModifiers: [(KeyModifiers, Modifiers)] = [
        (.shift, .shift), (.alt, .option), (.control, .control), (.superKey, .command),
    ]

    /// Pasted characters typed as Return: CR, LF and CRLF (one `Character`).
    private static let lineBreaks: Set<Character> = ["\r", "\n", "\r\n"]

    /// A pasted tab, typed as Tab.
    private static let tab: Character = "\t"

    /// A terminal key's place on the Mac's keyboard.
    private struct Position {
        /// The key code, or `nil` for a character no US key types.
        let keyCode: UInt16?

        /// Shift, when the character needs it on that key.
        let shift: Modifiers

        /// Whether the key types the press's text.
        let text: KeyText
    }

    /// Whether a key types text: characters do, named and function keys
    /// don't.
    private enum KeyText {
        case typed
        case empty
    }

    /// `press` as a key event of `phase` for window `windowID`, with
    /// `extra` held too; `nil` when there is nothing to send: a modifier
    /// key alone, an unmapped key, a function key the Mac lacks, or a
    /// character with no US key and no text.
    ///
    /// Only a down types text, without control characters and clamped
    /// for the wire, and none when `extra` holds Command (a prefix
    /// command).
    static func event(
        _ press: KeyPress, phase: KeyPhase, windowID: UInt32, adding extra: Modifiers = []
    ) -> KeyEvent? {
        guard let position = position(of: press.key) else {
            return nil
        }

        let typesText = position.text == .typed && phase == .down && !extra.contains(.command)
        let text = typesText ? typed(press.text) : ""
        guard position.keyCode != nil || !text.isEmpty else {
            return nil
        }

        let held = modifiers(press.modifiers).union(extra).union(position.shift)
        return KeyEvent(
            windowID: windowID, keyCode: position.keyCode, text: text, modifiers: held,
            phase: phase)
    }

    /// The Mac modifiers for the terminal's `modifiers`.
    static func modifiers(_ modifiers: KeyModifiers) -> Modifiers {
        var held: Modifiers = []
        for (terminal, mac) in macModifiers where modifiers.contains(terminal) {
            held.insert(mac)
        }
        return held
    }

    /// The key events that type a pasted `character`: down then up. CR,
    /// LF and CRLF are Return, a tab is Tab, and a character holding any
    /// other control character is nothing. Any other character is typed
    /// as its text, clamped for the wire, on its US key when it is one
    /// scalar that has one; with no such key and no text left after the
    /// clamp, it is nothing too, as in `event`.
    static func pasted(_ character: Character, windowID: UInt32) -> [KeyEvent] {
        if lineBreaks.contains(character) {
            return tapped(MacKeyCode.code(for: .enter), windowID: windowID)
        }
        if character == tab {
            return tapped(MacKeyCode.code(for: .tab), windowID: windowID)
        }
        guard !character.unicodeScalars.contains(where: ControlCharacters.contains) else {
            return []
        }

        let scalars = character.unicodeScalars
        let key = scalars.count == 1 ? scalars.first.flatMap(MacKeyCode.key(for:)) : nil
        let text = WireLimits.clampedForWire(String(character))
        guard key != nil || !text.isEmpty else {
            return []
        }
        return tapped(key?.code, text: text, modifiers: shift(for: key), windowID: windowID)
    }

    /// Where `key` sits on the Mac's keyboard; `nil` for a modifier key
    /// alone and an unmapped key.
    private static func position(of key: TerminalKey) -> Position? {
        switch key {
        case .character(let scalar):
            let macKey = MacKeyCode.key(for: scalar)
            return Position(keyCode: macKey?.code, shift: shift(for: macKey), text: .typed)
        case .named(let name):
            return Position(keyCode: MacKeyCode.code(for: name), shift: [], text: .empty)
        case .function(let number):
            return Position(keyCode: MacKeyCode.code(forFunction: number), shift: [], text: .empty)
        case .modifier, .unmapped:
            return nil
        }
    }

    /// A key's `text` as typed: without control characters, cut to whole
    /// characters that fit a wire string.
    private static func typed(_ text: String) -> String {
        WireLimits.clampedForWire(ControlCharacters.removed(from: text))
    }

    /// Shift, when `key` types its character only with Shift.
    private static func shift(for key: MacKey?) -> Modifiers {
        key?.level == .shifted ? .shift : []
    }

    /// A down typing `text`, then an up, with `modifiers` held.
    private static func tapped(
        _ keyCode: UInt16?, text: String = "", modifiers: Modifiers = [], windowID: UInt32
    ) -> [KeyEvent] {
        [
            KeyEvent(
                windowID: windowID, keyCode: keyCode, text: text, modifiers: modifiers,
                phase: .down),
            KeyEvent(
                windowID: windowID, keyCode: keyCode, text: "", modifiers: modifiers, phase: .up),
        ]
    }
}
