import SashwireCore
import Testing

@testable import SashwireCLI

// Presses are written as the parser reports them; a comment names the
// fixture row (file and label) each comes from, when one has it.
@Suite("Key translation")
struct KeyTranslationTests {
    private static let window: UInt32 = 42

    private static func press(
        _ key: TerminalKey, _ modifiers: KeyModifiers = [], text: String = ""
    ) -> KeyPress {
        KeyPress(key: key, modifiers: modifiers, action: .press, text: text)
    }

    // A key down for window 42.
    private static func down(
        _ keyCode: UInt16?, _ text: String = "", _ modifiers: Modifiers = []
    ) -> KeyEvent {
        KeyEvent(windowID: window, keyCode: keyCode, text: text, modifiers: modifiers, phase: .down)
    }

    // A key up for window 42; ups carry no text.
    private static func up(_ keyCode: UInt16?, _ modifiers: Modifiers = []) -> KeyEvent {
        KeyEvent(windowID: window, keyCode: keyCode, text: "", modifiers: modifiers, phase: .up)
    }

    // `keyPress` translated as a key down for window 42.
    private static func translated(
        _ keyPress: KeyPress, adding extra: Modifiers = []
    ) -> KeyEvent? {
        KeyTranslation.event(keyPress, phase: .down, windowID: window, adding: extra)
    }

    @Test("a Kitty key with text is its key code with its text")
    func kittyTextKey() {
        // ghostty-1.4.0-macos-kitty.tsv "a with its text": press a "a".
        let keyPress = Self.press(.character("a"), text: "a")

        #expect(
            KeyTranslation.event(keyPress, phase: .down, windowID: 42)
                == KeyEvent(windowID: 42, keyCode: 0, text: "a", modifiers: [], phase: .down))
    }

    @Test("a shifted Kitty letter keeps its key, its text and Shift")
    func shiftedLetter() {
        // ghostty-1.4.0-macos-kitty.tsv "shift+a, alternate key A": press a+shift "A".
        let keyPress = Self.press(.character("a"), .shift, text: "A")

        #expect(Self.translated(keyPress) == Self.down(0, "A", [.shift]))
    }

    @Test("a legacy uppercase letter is its key with Shift added")
    func legacyUppercaseAddsShift() {
        // ghostty-1.4.0-macos-legacy.tsv "shift+a": tap A "A".
        let keyPress = KeyPress(key: .character("A"), modifiers: [], action: .tap, text: "A")

        #expect(Self.translated(keyPress) == Self.down(0, "A", [.shift]))
    }

    @Test("super becomes Command")
    func superBecomesCommand() {
        // ghostty-1.4.0-macos-kitty.tsv "cmd+c, cmd let go first": press c+super.
        #expect(
            Self.translated(Self.press(.character("c"), .superKey)) == Self.down(8, "", [.command]))
    }

    @Test("alt becomes Option, on the key itself, for macOS to compose")
    func altBecomesOption() {
        // ghostty-1.4.0-macos-kitty.tsv "option+e has no text: macOS composes": press e+alt.
        #expect(
            Self.translated(Self.press(.character("e"), .alt)) == Self.down(0x0E, "", [.option]))
    }

    @Test("control stays Control")
    func controlKept() {
        // ghostty-1.4.0-macos-kitty.tsv "ctrl+c": press c+ctrl.
        #expect(
            Self.translated(Self.press(.character("c"), .control)) == Self.down(8, "", [.control]))
    }

    @Test("Caps Lock, Num Lock, hyper and meta are dropped")
    func locksDropped() {
        #expect(KeyTranslation.modifiers([.capsLock, .numLock, .hyper, .meta]) == [])
    }

    @Test("a key up types no text")
    func upHasNoText() {
        let keyPress = Self.press(.character("a"), text: "a")

        #expect(
            KeyTranslation.event(keyPress, phase: .up, windowID: Self.window) == Self.up(0))
    }

    @Test("a named key is its key code, with no text")
    func namedKey() {
        // ghostty-1.4.0-macos-kitty.tsv "enter down, up": press enter.
        #expect(Self.translated(Self.press(.named(.enter))) == Self.down(0x24))
    }

    @Test(
        "a function key is its key code; one the Mac lacks is nothing",
        arguments: [(5, UInt16?.some(0x60)), (21, nil)] as [(Int, UInt16?)]
    )
    func functionKey(number: Int, keyCode: UInt16?) {
        // F5 is ghostty-1.4.0-macos-kitty.tsv "F5"; the Mac's keys stop at F20.
        let expected = keyCode.map { Self.down($0) }

        #expect(Self.translated(Self.press(.function(number))) == expected)
    }

    @Test(
        "named and function keys type no text, even when the terminal sends some",
        arguments: [TerminalKey.named(.tab), .function(5)]
    )
    func namedKeysTypeNothing(key: TerminalKey) throws {
        let event = try #require(Self.translated(Self.press(key, text: "x")))

        #expect(event.text.isEmpty)
    }

    @Test("a character no US key types is sent as text without a key code")
    func textOnlyCharacter() {
        // xterm-spec.tsv "UTF-8 letter": tap é "é".
        let keyPress = KeyPress(key: .character("é"), modifiers: [], action: .tap, text: "é")

        #expect(Self.translated(keyPress) == Self.down(nil, "é"))
    }

    @Test(
        "a key with no key code and no text, a modifier key or an unmapped key is nothing",
        arguments: [
            press(.character("é"), .control),
            // ghostty-1.4.0-macos-kitty.tsv "left shift down": press mod:shift+shift.
            press(.modifier(.shift), .shift),
            // kitty-keyboard-spec.tsv "caps lock key is unmapped": press unmapped:57358.
            press(.unmapped(57_358)),
        ]
    )
    func nothingToType(keyPress: KeyPress) {
        #expect(Self.translated(keyPress) == nil)
    }

    @Test("control characters are removed from a key's text")
    func controlTextStripped() {
        #expect(Self.translated(Self.press(.character("a"), text: "a\u{7}")) == Self.down(0, "a"))
    }

    @Test("a key's text too long for the wire is clamped, so it can be sent")
    func keyTextClampedForWire() throws {
        let text = String(repeating: "a", count: WireLimits.maxStringBytes + 1)
        let event = try #require(Self.translated(Self.press(.character("a"), text: text)))

        #expect(event.text == String(repeating: "a", count: WireLimits.maxStringBytes))
        #expect(throws: Never.self) { try WireEncoder.encode(.input(.key(event))) }
    }

    @Test("a key sent with Command added types no text")
    func commandDropsText() {
        // ghostty-1.4.0-macos-kitty.tsv "a with its text": press a "a".
        let keyPress = Self.press(.character("a"), text: "a")

        #expect(Self.translated(keyPress, adding: [.command]) == Self.down(0, "", [.command]))
    }

    @Test(
        "a pasted character is typed down and up; line breaks are Return, a tab is Tab",
        arguments: [
            ("a", [down(0, "a"), up(0)]),
            ("A", [down(0, "A", [.shift]), up(0, [.shift])]),
            ("\r\n", [down(0x24), up(0x24)]),
            ("\r", [down(0x24), up(0x24)]),
            ("\n", [down(0x24), up(0x24)]),
            ("\t", [down(0x30), up(0x30)]),
            ("\u{7}", []),
            ("\u{9B}", []),
            ("é", [down(nil, "é"), up(nil)]),
            ("e\u{301}", [down(nil, "e\u{301}"), up(nil)]),
        ] as [(Character, [KeyEvent])]
    )
    func pastedCharacters(character: Character, events: [KeyEvent]) {
        #expect(KeyTranslation.pasted(character, windowID: Self.window) == events)
    }

    @Test("a pasted character with no key whose text the wire can't hold is nothing")
    func pastedClampedForWire() throws {
        // One character: a base letter and 3 000 two-byte combining accents.
        // Clamped for the wire it is empty, and no one key types it.
        let text = "e" + String(repeating: "\u{301}", count: 3_000)
        let character = try #require(text.first)
        #expect(String(character).utf8.count == 6_001)

        #expect(KeyTranslation.pasted(character, windowID: Self.window) == [])
    }
}
