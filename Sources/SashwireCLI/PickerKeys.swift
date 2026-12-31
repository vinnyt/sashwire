import SashwireCore

/// What a key, a click or a paste does in a picker.
enum PickerCommand: Equatable, Sendable {
    /// Adds the text to the end of the filter.
    case type(String)

    /// Deletes the filter's last character.
    case deleteBackward

    /// Empties the filter.
    case clearQuery

    /// Moves the selection this many rows, down when positive.
    case move(Int)

    /// Moves the selection up a screenful.
    case pageUp

    /// Moves the selection down a screenful.
    case pageDown

    /// Selects the first row.
    case first

    /// Selects the last row.
    case last

    /// Chooses the selected row.
    case choose

    /// A click on 0-based row `row`: the terminal's row as the keys read
    /// it; the pane's, counted from its top, once the flow hands it to
    /// the picker (ShowFlow+Picker).
    case click(row: Int)

    /// Esc: back to what was there before, or out of the pane.
    case back

    /// Prefix `q`: ends the session.
    case quit

    /// Ctrl-C: out of the pane, whatever waits.
    case interrupt

    /// Opens the key help.
    case help

    /// With splits on, a pane key: prefix `|`, `-`, `o`, `x` or an arrow.
    case pane(PaneCommand)
}

/// Turns what the terminal sends while a picker is up into picker
/// commands:
///
/// ```
/// Ctrl-C ------------------------------> interrupt, whatever waits
/// Kitty tap a stall left behind (KittyTaps) --> nothing
/// key --prefix (PrefixKeys)--> q quit, ? help, with splits on a pane key
///                               pane, any other prefix key nothing
///     --not the prefix's-----> named keys, Ctrl-U, Ctrl-P, Ctrl-N, text
/// left press ---------------------------> click(row:)
/// wheel up, down -----------------------> move(-1), move(1)
/// paste text, controls and line breaks dropped --> type
/// ```
///
/// Plain `q` is a letter like any other. Releases do nothing; repeats act
/// as presses, but for Esc's: a held Esc goes back once, as Esc before a
/// window's first frame does (`ShowFlow.forward(_:_:)`).
struct PickerKeys {
    /// One row up, and one down.
    private static let rowUp = PickerCommand.move(-1)
    private static let rowDown = PickerCommand.move(1)

    /// What each named key does; keys not here do nothing.
    private static let namedCommands: [NamedKey: PickerCommand] = [
        .backspace: .deleteBackward,
        .up: rowUp,
        .down: rowDown,
        .pageUp: .pageUp,
        .pageDown: .pageDown,
        .home: .first,
        .end: .last,
        .enter: .choose,
        .escape: .back,
    ]

    /// Keys whose repeats do nothing: a held Esc that went back, or closed
    /// the help, mustn't then quit; a held Enter that opened an ask
    /// mustn't then answer it.
    private static let unrepeated: [TerminalKey] = [.named(.escape), .named(.enter)]

    /// What each character does with Control alone; Ctrl-C is apart.
    private static let controlCommands: [Unicode.Scalar: PickerCommand] = [
        "u": .clearQuery, "p": rowUp, "n": rowDown,
    ]

    /// Modifiers that stop a key typing its text.
    private static let commandModifiers: KeyModifiers = [.control, .alt, .superKey]

    private let keyboard: KeyboardProtocol
    private let mouse: MouseEncoding
    private var prefix: PrefixKeys

    /// Picker keys reading keys and mouse positions as `modes` report
    /// them, with the pane keys acting only when `splits` is on.
    init(modes: InputModes, splits: SplitsSwitch = .off) {
        keyboard = modes.keyboard
        mouse = modes.mouse
        prefix = PrefixKeys(keyboard: modes.keyboard, splits: splits)
    }

    /// Forgets a prefix waiting for its key, as focus leaving the pane
    /// does: the pickers share these keys, so a prefix armed in one
    /// mustn't act in another.
    mutating func disarm() {
        prefix.disarm()
    }

    /// The commands `input` makes. `cell` turns pixel mouse positions into
    /// rows.
    mutating func commands(for input: TerminalInput, cell: CellSize) -> [PickerCommand] {
        command(for: input, cell: cell).map { [$0] } ?? []
    }

    /// The command `input` makes, if any.
    private mutating func command(for input: TerminalInput, cell: CellSize) -> PickerCommand? {
        if ShowFlow.isInterrupt(input) {
            return .interrupt
        }

        switch input {
        case .key(let press):
            return key(press)
        case .mouse(let report):
            return pointer(report, cell: cell)
        case .paste(let event):
            return pasted(event)
        case .focus, .graphicsReply, .deviceAttributes, .statusReport, .cellSize, .keyboardFlags,
            .modeReport:
            return nil
        }
    }

    /// What the prefix makes of `press`, then the key itself when the
    /// prefix passes it. A Kitty-mode tap a stall left behind is dropped
    /// first, as the forwarder drops it, so it never reaches the prefix
    /// and a timed-out ESC never goes back. Releases do nothing, nor do
    /// the repeats of `unrepeated` keys.
    private mutating func key(_ press: KeyPress) -> PickerCommand? {
        guard let press = KittyTaps.admitted(press, keyboard: keyboard) else {
            return nil
        }
        if press.action == .release {
            return nil
        }
        if press.action == .repeated, Self.unrepeated.contains(press.key) {
            return nil
        }

        switch prefix.decide(press) {
        case .pass:
            return Self.passed(press)
        case .quit:
            return .quit
        case .help:
            return .help
        case .pane(let command):
            return .pane(command)
        case .swallow, .windows, .sendPrefix, .sendWithCommand:
            return nil
        }
    }

    /// A key the prefix passed: a named key, a Control command, or the
    /// text of a key pressed without Control, Alt or Super. Caps Lock and
    /// Num Lock don't count.
    private static func passed(_ press: KeyPress) -> PickerCommand? {
        let held = press.modifiers.subtracting(.locks)
        if case .named(let name) = press.key {
            return namedCommands[name]
        }
        if case .character(let character) = press.key, held == .control {
            return controlCommands[character]
        }
        guard held.isDisjoint(with: commandModifiers) else {
            return nil
        }

        return typed(press.text)
    }

    /// A left press clicks the screen row under it (`PaneMouse`); the
    /// wheel moves a row.
    private func pointer(_ report: MouseReport, cell: CellSize) -> PickerCommand? {
        switch report.action {
        case .press(.left):
            return PaneMouse.row(atY: report.y, encoding: mouse, cell: cell).map {
                .click(row: $0)
            }
        case .wheel(.up):
            return Self.rowUp
        case .wheel(.down):
            return Self.rowDown
        case .press, .release, .motion, .wheel:
            return nil
        }
    }

    /// A paste's text types; its start disarms the prefix, as pasted
    /// text never reaches it, so the key after the paste isn't taken as
    /// the prefix's.
    private mutating func pasted(_ event: PasteEvent) -> PickerCommand? {
        switch event {
        case .started:
            prefix.disarm()
            return nil
        case .text(let text):
            return Self.typed(text)
        case .ended:
            return nil
        }
    }

    /// Types `text` without its control characters and line breaks;
    /// `nil` when nothing is left.
    private static func typed(_ text: String) -> PickerCommand? {
        let kept = ControlCharacters.removed(from: text).filter { !$0.isNewline }
        return kept.isEmpty ? nil : .type(kept)
    }
}
