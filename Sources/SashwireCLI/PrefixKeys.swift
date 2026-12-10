import SashwireCore

/// What the prefix makes of a key.
enum PrefixDecision: Equatable {
    /// Not the prefix's: the key goes to the window as it is.
    case pass

    /// The prefix's: nothing is sent.
    case swallow

    /// Prefix `q` or `Q`: the show ends.
    case quit

    /// Prefix `w`: the window picker opens.
    case windows

    /// Prefix `?`: the key help opens.
    case help

    /// The prefix twice: Ctrl-] itself goes to the window.
    case sendPrefix

    /// The prefix, then another key: that key goes to the window with
    /// Command, without its text.
    case sendWithCommand
}

/// The prefix, Ctrl-], and the key after it. There is no timeout: once
/// armed, the prefix waits for the next key.
///
/// ```
/// idle --Ctrl-]--> armed --q or Q-----------------> quit
///                        --w----------------------> windows
///                        --?----------------------> help
///                        --Ctrl-]-----------------> send Ctrl-]
///                        --reserved key or arrow--> nothing
///                        --any other key----------> the key + Command
///
/// With legacy keys a capital letter is matched as its lowercase: W as w.
/// ```
///
/// Releases, repeats, modifier keys alone and keys Sashwire doesn't use
/// (Caps Lock's own key, for one) leave it armed. Caps Lock and
/// Num Lock never count as modifiers: with Kitty keys every event reports
/// them, and Ctrl-C goes to the window, so prefix `q` must quit whatever
/// the locks. Legacy keys can't tell Caps Lock from Shift, so there an
/// ASCII capital is matched as its lowercase letter, and Cmd-Shift with a
/// bound or reserved letter can't be sent through the prefix; Kitty keys
/// report the two apart, so Shift-W is Cmd-Shift-W.
struct PrefixKeys {
    /// Characters kept for later bindings (splits, the menu). After the
    /// prefix they do nothing yet, so adding those bindings never changes
    /// what a key does. The arrows are kept too.
    static let reserved: Set<Character> = ["|", "-", "o", "m", "x"]

    /// Ctrl-], which arms the prefix, as `.sendPrefix` sends it.
    static let prefix = KeyPress(
        key: .character("]"), modifiers: .control, action: .tap, text: "")

    /// The characters that quit after the prefix. `Q` too: Shift-Cmd-Q is
    /// never posted anyway (it logs out).
    private static let quitCharacters: Set<Character> = ["q", "Q"]

    /// The other bound characters, and what each does after the prefix.
    private static let bound: [Character: PrefixDecision] = ["w": .windows, "?": .help]

    /// Modifiers that make `q` a command rather than quit.
    private static let commandModifiers: KeyModifiers = [.control, .alt, .superKey]

    /// The arrows, which do nothing after the prefix without modifiers.
    private static let arrows: [TerminalKey] = [
        .named(.left), .named(.right), .named(.up), .named(.down),
    ]

    /// Whether Ctrl-] came and the next key hasn't yet.
    private(set) var isArmed: Bool

    /// How the terminal reports keys.
    private let keyboard: KeyboardProtocol

    /// A prefix that isn't armed, reading keys in `keyboard`'s protocol.
    init(keyboard: KeyboardProtocol) {
        isArmed = false
        self.keyboard = keyboard
    }

    /// What `press` does, given the keys before it.
    mutating func decide(_ press: KeyPress) -> PrefixDecision {
        guard isArmed else {
            return arm(on: press)
        }

        switch press.action {
        case .release:
            return .pass
        case .repeated:
            return .swallow
        case .press, .tap:
            break
        }
        if Self.keepsArmed(press.key) {
            return .swallow
        }

        isArmed = false
        return command(after: press)
    }

    /// Forgets a prefix waiting for its key.
    mutating func disarm() {
        isArmed = false
    }

    /// Whether `key` leaves the prefix armed: a modifier key alone, or a
    /// key Sashwire doesn't use, such as Caps Lock turned on to type `q`.
    private static func keepsArmed(_ key: TerminalKey) -> Bool {
        switch key {
        case .modifier, .unmapped:
            true
        case .character, .named, .function:
            false
        }
    }

    /// Arms on Ctrl-]; any other key passes.
    private mutating func arm(on press: KeyPress) -> PrefixDecision {
        guard Self.isPrefix(press) else {
            return .pass
        }
        isArmed = true
        return .swallow
    }

    /// Whether `press` is Ctrl-] going down, whatever else is held.
    private static func isPrefix(_ press: KeyPress) -> Bool {
        let wentDown = press.action == .press || press.action == .tap
        return wentDown && press.key == prefix.key && press.modifiers.contains(.control)
    }

    /// What the key after the prefix does.
    private func command(after press: KeyPress) -> PrefixDecision {
        if Self.isPrefix(press) {
            return .sendPrefix
        }

        let held = press.modifiers.subtracting(.locks)
        let character = matchedCharacter(press)
        if let character, Self.quitCharacters.contains(character),
            held.isDisjoint(with: Self.commandModifiers)
        {
            return .quit
        }
        if let character, let decision = Self.bound[character] {
            return decision
        }
        if let character, Self.reserved.contains(character) {
            return .swallow
        }
        if Self.arrows.contains(press.key), held.isEmpty {
            return .swallow
        }
        return .sendWithCommand
    }

    /// The character the bindings match for `press`: the character it
    /// types, an ASCII capital as its lowercase letter in legacy mode.
    private func matchedCharacter(_ press: KeyPress) -> Character? {
        guard let character = Self.typedCharacter(press) else {
            return nil
        }
        guard keyboard == .legacy, character.isASCII, character.isUppercase else {
            return character
        }

        // An ASCII capital's lowercase is one ASCII letter.
        return Character(character.lowercased())
    }

    /// The character `press` types: its text, else its key's character;
    /// `nil` for text of more than one character and for a key with no
    /// character.
    ///
    /// With Caps Lock on and Shift up it is the key's character: Kitty
    /// names a key by what it types without modifiers, while its text is
    /// Caps Lock's capital (`q` arrives with the text `Q`).
    private static func typedCharacter(_ press: KeyPress) -> Character? {
        var keyCharacter: Character?
        if case .character(let scalar) = press.key {
            keyCharacter = Character(scalar)
        }

        let capsOnly = press.modifiers.contains(.capsLock) && !press.modifiers.contains(.shift)
        if press.text.isEmpty || capsOnly {
            return keyCharacter
        }
        return press.text.count == 1 ? press.text.first : nil
    }
}
