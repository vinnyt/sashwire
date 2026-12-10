import SashwireCore
import Testing

@testable import SashwireCLI

// Presses are written as the parser reports them; a comment names the
// fixture row (file and label) each comes from, when one has it.
@Suite("Prefix keys", .timeLimit(.minutes(1)))
struct PrefixKeysTests {
    private static func press(
        _ key: TerminalKey, _ modifiers: KeyModifiers = [], text: String = ""
    ) -> KeyPress {
        KeyPress(key: key, modifiers: modifiers, action: .press, text: text)
    }

    private static func tap(
        _ key: TerminalKey, _ modifiers: KeyModifiers = [], text: String = ""
    ) -> KeyPress {
        KeyPress(key: key, modifiers: modifiers, action: .tap, text: text)
    }

    // ghostty-1.4.0-macos-kitty.tsv "prefix ctrl+], then tab, q and space":
    // press ]+ctrl.
    private static let prefixPress = press(.character("]"), .control)

    // ghostty-1.4.0-macos-kitty.tsv "prefix ctrl+], then tab, q and space":
    // press q "q".
    private static let quitPress = press(.character("q"), text: "q")

    // A prefix reading `keyboard`'s keys that Ctrl-] has armed.
    private static func armed(_ keyboard: KeyboardProtocol = .kitty) -> PrefixKeys {
        var prefix = PrefixKeys(keyboard: keyboard)
        _ = prefix.decide(prefixPress)
        return prefix
    }

    @Test("Ctrl-] arms the prefix and is swallowed")
    func prefixArms() {
        var prefix = PrefixKeys(keyboard: .kitty)

        #expect(prefix.decide(Self.prefixPress) == .swallow)
        #expect(prefix.isArmed)
    }

    @Test(
        "without the prefix, every other key passes and nothing arms",
        arguments: [
            quitPress,
            // ghostty-1.4.0-macos-legacy.tsv "ctrl+c": tap c+ctrl.
            tap(.character("c"), .control),
            KeyPress(key: .character("]"), modifiers: .control, action: .release, text: ""),
            KeyPress(key: .character("]"), modifiers: .control, action: .repeated, text: ""),
            press(.character("]")),
        ]
    )
    func idlePasses(keyPress: KeyPress) {
        var prefix = PrefixKeys(keyboard: .kitty)

        #expect(prefix.decide(keyPress) == .pass)
        #expect(!prefix.isArmed)
    }

    @Test("prefix q quits")
    func prefixThenQQuits() {
        var prefix = Self.armed()

        #expect(prefix.decide(Self.quitPress) == .quit)
        #expect(!prefix.isArmed)
    }

    @Test("the prefix twice sends the prefix")
    func prefixTwiceSendsPrefix() {
        var prefix = Self.armed()

        #expect(prefix.decide(Self.prefixPress) == .sendPrefix)
        #expect(!prefix.isArmed)
    }

    @Test("the prefix and another key send that key with Command")
    func prefixThenKeySendsCommand() {
        var prefix = Self.armed()

        #expect(prefix.decide(Self.press(.character("c"))) == .sendWithCommand)
        #expect(!prefix.isArmed)
    }

    @Test("a modifier key alone keeps the prefix armed")
    func modifierKeysKeepItArmed() {
        var prefix = Self.armed()

        // ghostty-1.4.0-macos-kitty.tsv "left shift down": press mod:shift+shift.
        #expect(prefix.decide(Self.press(.modifier(.shift), .shift)) == .swallow)
        #expect(prefix.isArmed)
        #expect(prefix.decide(Self.press(.character("z"), .shift, text: "Z")) == .sendWithCommand)
    }

    @Test("a key Sashwire doesn't use, such as Caps Lock, keeps the prefix armed")
    func unmappedKeysKeepItArmed() {
        var prefix = Self.armed()

        // kitty-keyboard-spec.tsv "caps lock key is unmapped": press unmapped:57358.
        #expect(prefix.decide(Self.press(.unmapped(57_358))) == .swallow)
        #expect(prefix.isArmed)
        #expect(prefix.decide(Self.press(.character("q"), .capsLock, text: "Q")) == .quit)
    }

    @Test(
        "keys reserved for later bindings do nothing after the prefix",
        arguments: [
            tap(.character("|"), text: "|"),
            press(.character("\\"), .shift, text: "|"),
            press(.character("-"), text: "-"),
            press(.character("o"), text: "o"),
            press(.character("m"), text: "m"),
            press(.character("x"), text: "x"),
            // ghostty-1.4.0-macos-kitty.tsv "left down, up": press left.
            press(.named(.left)),
            press(.named(.right)),
            // ghostty-1.4.0-macos-kitty.tsv "up down, up": press up.
            press(.named(.up)),
            press(.named(.down)),
        ]
    )
    func reservedKeysDoNothing(keyPress: KeyPress) {
        var prefix = Self.armed()

        #expect(prefix.decide(keyPress) == .swallow)
        #expect(!prefix.isArmed)
    }

    @Test(
        "after the prefix, an arrow with modifiers and q with ctrl, alt or super are commands",
        arguments: [
            // ghostty-1.4.0-macos-kitty.tsv "shift+left": press left+shift.
            press(.named(.left), .shift),
            press(.character("q"), .control),
            press(.character("q"), .alt),
            press(.character("q"), .superKey),
        ]
    )
    func modifiedKeysAreCommands(keyPress: KeyPress) {
        var prefix = Self.armed()

        #expect(prefix.decide(keyPress) == .sendWithCommand)
    }

    @Test("releases pass while the prefix is armed, and it stays armed")
    func releasesPassWhileArmed() {
        var prefix = Self.armed()
        let release = KeyPress(
            key: .character("]"), modifiers: .control, action: .release, text: "")

        #expect(prefix.decide(release) == .pass)
        #expect(prefix.isArmed)
    }

    @Test("repeats are swallowed while the prefix is armed, and it stays armed")
    func repeatsSwallowedWhileArmed() {
        var prefix = Self.armed()
        let repeated = KeyPress(
            key: .character("]"), modifiers: .control, action: .repeated, text: "")

        #expect(prefix.decide(repeated) == .swallow)
        #expect(prefix.isArmed)
    }

    @Test("a legacy Ctrl-] tap arms the prefix")
    func legacyTapArms() {
        var prefix = PrefixKeys(keyboard: .legacy)

        // ghostty-1.4.0-macos-legacy.tsv "ctrl+]": tap ]+ctrl.
        #expect(prefix.decide(Self.tap(.character("]"), .control)) == .swallow)
        #expect(prefix.isArmed)
    }

    @Test("in Kitty mode Shift-Q after the prefix quits too: Shift-Cmd-Q would log out")
    func shiftQQuits() {
        var prefix = Self.armed(.kitty)

        #expect(prefix.decide(Self.press(.character("q"), .shift, text: "Q")) == .quit)
    }

    @Test(
        "prefix w opens the windows; prefix ? the help",
        arguments: [KeyboardProtocol.kitty, .legacy],
        [
            (press(.character("w"), text: "w"), PrefixDecision.windows),
            // Shift-/, as Kitty reports it.
            (press(.character("/"), .shift, text: "?"), .help),
            // ghostty-1.4.0-macos-legacy.tsv "a", with ?: tap ? "?".
            (tap(.character("?"), text: "?"), .help),
        ]
    )
    func boundKeys(
        keyboard: KeyboardProtocol, bound: (keyPress: KeyPress, decision: PrefixDecision)
    ) {
        var prefix = Self.armed(keyboard)

        #expect(prefix.decide(bound.keyPress) == bound.decision)
        #expect(!prefix.isArmed)
    }

    // Caps Lock can't be told from Shift there, so Cmd-Shift with one of
    // these letters can't be sent through the prefix.
    @Test(
        "in legacy mode an uppercase bound or reserved letter acts as lowercase",
        arguments: [
            // ghostty-1.4.0-macos-legacy.tsv "shift+a", with W: tap W "W".
            (tap(.character("W"), text: "W"), PrefixDecision.windows),
            (tap(.character("O"), text: "O"), .swallow),
            (tap(.character("M"), text: "M"), .swallow),
            (tap(.character("X"), text: "X"), .swallow),
            (tap(.character("Q"), text: "Q"), .quit),
            // A letter bound to nothing is still sent with Command.
            (tap(.character("Z"), text: "Z"), .sendWithCommand),
        ]
    )
    func legacyCaps(keyPress: KeyPress, decision: PrefixDecision) {
        var prefix = Self.armed(.legacy)

        #expect(prefix.decide(keyPress) == decision)
    }

    @Test("in Kitty mode Shift-W after the prefix is sent with Command")
    func kittyShiftW() {
        var prefix = Self.armed(.kitty)

        #expect(prefix.decide(Self.press(.character("w"), .shift, text: "W")) == .sendWithCommand)

        // Caps Lock on, Shift up: Kitty names the key w, its text Caps Lock's W.
        prefix = Self.armed(.kitty)
        #expect(prefix.decide(Self.press(.character("w"), .capsLock, text: "W")) == .windows)
    }

    @Test("w and ? are no longer reserved")
    func reservedSet() {
        #expect(PrefixKeys.reserved == ["|", "-", "o", "m", "x"])
    }

    @Test(
        "Ctrl-] arms whatever else is held, Caps Lock and Num Lock included",
        arguments: [
            press(.character("]"), [.control, .shift]),
            press(.character("]"), [.control, .capsLock]),
            press(.character("]"), [.control, .numLock]),
        ]
    )
    func prefixIgnoresOtherModifiers(keyPress: KeyPress) {
        var prefix = PrefixKeys(keyboard: .kitty)

        #expect(prefix.decide(keyPress) == .swallow)
        #expect(prefix.isArmed)
        #expect(prefix.decide(keyPress) == .sendPrefix)
    }

    @Test(
        "Caps Lock and Num Lock don't stop prefix q quitting",
        arguments: [
            // Caps Lock on: Kitty names the key q and its text is Caps Lock's Q.
            press(.character("q"), .capsLock, text: "Q"),
            press(.character("q"), .numLock, text: "q"),
            press(.character("q"), [.capsLock, .numLock], text: "Q"),
        ]
    )
    func locksIgnoredForQuit(keyPress: KeyPress) {
        var prefix = Self.armed()

        #expect(prefix.decide(keyPress) == .quit)
    }

    @Test(
        "Caps Lock and Num Lock don't change what a reserved key does",
        arguments: [
            press(.character("o"), .capsLock, text: "O"),
            press(.named(.left), .capsLock),
            press(.named(.down), .numLock),
        ]
    )
    func locksIgnoredForReserved(keyPress: KeyPress) {
        var prefix = Self.armed()

        #expect(prefix.decide(keyPress) == .swallow)
    }

    @Test("with Caps Lock on, a shifted Q after the prefix quits too")
    func capsLockShiftQQuits() {
        var prefix = Self.armed()
        let keyPress = Self.press(.character("q"), [.capsLock, .shift], text: "Q")

        #expect(prefix.decide(keyPress) == .quit)
    }

    @Test("text of more than one character is a command after the prefix")
    func longTextIsCommand() {
        var prefix = Self.armed()

        #expect(prefix.decide(Self.press(.character("q"), text: "qq")) == .sendWithCommand)
    }

    @Test("disarming forgets the prefix")
    func disarmForgets() {
        var prefix = Self.armed()

        prefix.disarm()

        #expect(!prefix.isArmed)
        #expect(prefix.decide(Self.quitPress) == .pass)
    }
}
