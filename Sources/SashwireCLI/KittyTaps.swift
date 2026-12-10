import SashwireCore

/// Which key taps are real keys. In Kitty mode real keys arrive as CSI
/// sequences, so a tap there is typed text, a Ghostty keybind's bytes, or
/// what a stall left behind. The forwarder and the picker both read keys
/// through `admitted(_:keyboard:)`, so a stalled tail is never typed into
/// a window or a filter, and a timed-out ESC never quits the picker.
enum KittyTaps {
    /// The keys Ghostty's default keybinds stand for. In Kitty mode real
    /// keys arrive as CSI sequences, so these bytes come from the
    /// bindings (capture: Cmd-Left gave `0x01`, Opt-Left `ESC b`).
    /// A keybind added later joins this list.
    private static let ghosttyKeybinds = [
        // 0x01: Cmd-Left.
        Keybind(tapped: "a", with: .control, pressed: .left, holding: .superKey),
        // 0x05: Cmd-Right.
        Keybind(tapped: "e", with: .control, pressed: .right, holding: .superKey),
        // ESC b: Opt-Left.
        Keybind(tapped: "b", with: .alt, pressed: .left, holding: .alt),
        // ESC f: Opt-Right.
        Keybind(tapped: "f", with: .alt, pressed: .right, holding: .alt),
    ]

    /// `press` as it is; in Kitty mode (`keyboard`) a tap is the key its
    /// Ghostty keybind stands for, `press` itself when it is typed text,
    /// and `nil`, dropped, otherwise. Real keys arrive as CSI sequences
    /// there, so any other tap is the tail of a stalled sequence, a
    /// timed-out ESC or ESC + introducer, or the plain bytes of a stalled
    /// paste's rest: never to be typed.
    static func admitted(_ press: KeyPress, keyboard: KeyboardProtocol) -> KeyPress? {
        guard keyboard == .kitty, press.action == .tap else {
            return press
        }
        if isTypedText(press) {
            return press
        }
        return ghosttyKeybinds.first { $0.matches(press) }?.pressed
    }

    /// Whether a Kitty-mode tap is text an input method, dictation or
    /// the emoji picker typed, which arrives as UTF-8 bytes rather
    /// than key events: text with no ASCII and no control character,
    /// without Alt. Stalled tails, timed-out escapes and Alt taps are
    /// ASCII or have Alt. It is sent as text-only keys; it can't be the
    /// prefix. Cost: the non-ASCII text of a stalled paste's rest is
    /// typed.
    private static func isTypedText(_ press: KeyPress) -> Bool {
        let scalars = press.text.unicodeScalars
        return !press.modifiers.contains(.alt) && !scalars.isEmpty
            && scalars.allSatisfy { !$0.isASCII && !ControlCharacters.contains($0) }
    }
}

/// A Ghostty keybind: the tap its bytes decode to and the key pressed.
private struct Keybind {
    /// The tapped character and its modifiers, exactly.
    private let character: Unicode.Scalar
    private let modifiers: KeyModifiers

    /// The key the person pressed, as a tap.
    let pressed: KeyPress

    init(
        tapped character: Unicode.Scalar, with modifiers: KeyModifiers,
        pressed key: NamedKey, holding held: KeyModifiers
    ) {
        self.character = character
        self.modifiers = modifiers
        self.pressed = KeyPress(key: .named(key), modifiers: held, action: .tap, text: "")
    }

    /// Whether `press` is this keybind's tap.
    func matches(_ press: KeyPress) -> Bool {
        press.key == .character(character) && press.modifiers == modifiers
    }
}
