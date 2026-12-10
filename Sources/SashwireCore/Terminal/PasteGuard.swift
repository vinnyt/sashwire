// Defence in depth for pastes (CAS-99). A paste whose text holds the end
// marker, `ESC[201~`, ends there, and the rest of its text is read as
// input: Cmd shortcuts, the prefix, arrows, clicks. Keeping the marker out
// is the terminal's job (docs/SECURITY-MODEL.md, Known limit 19); this
// narrows what gets through when it doesn't.

/// Reads the parser's output from each paste's end until reads pause, and
/// drops input a paste couldn't have typed into what reads it. Right
/// behind a paste's end, that input most likely came from the paste's own
/// text:
///
/// ```
/// ESC[200~ text ESC[201~ ESC[113;9u … ESC[201~
///               └ ends ┘ └ Cmd-Q ┘
///                         dropped
/// ```
///
/// From a paste's end until no read came for `window`, it drops the
/// mouse, any key with Option, Control or Command (so the prefix, Ctrl-],
/// and the commands after it), and any other key but text, Return and
/// Tab: arrows, function keys, Escape, Backspace, Return or Tab with
/// Shift. Return and Tab pass only to the window, which a paste types
/// them into anyway; the picker and the help take Return to choose or
/// close, where a paste's own line breaks do nothing (`Reader`). What
/// passes:
/// - text, with Shift too, as a paste types capitals;
/// - Return and Tab, to the window;
/// - releases without Option, Control or Command, which only let go of a
///   key, so a Cmd let go right after Cmd-V is still seen;
/// - pastes: one that starts in the window is still a paste, and its end
///   starts the window again;
/// - focus changes and the terminal's replies, which type nothing.
///
/// Time comes from the caller: when each read arrived. Any read while
/// guarding keeps the guard up, so it ends only once no read came for
/// `window`: bytes the parser makes no input of (an OSC string, an
/// unknown sequence) can't push a key past it while they keep arriving.
/// But a large paste arrives in bursts about one round trip apart, as TCP
/// ramps up after the link sat idle: on a link with a round trip of about
/// 50 ms or more, input right after a gap between bursts gets through, as
/// does any rest held back longer. So this is a second layer; the
/// terminal's filter is the defence.
public struct PasteGuard: Sendable {
    /// How long input is guarded after a paste ends, and after each read
    /// while guarding.
    ///
    /// Long enough for the rest of a paste the terminal wrote at once: its
    /// reads arrive back to back, well under a millisecond apart, or one
    /// or two ticks apart when OpenSSH's keystroke timing obfuscation
    /// holds a short write for its 20 ms clock. Short enough that a person
    /// rarely presses a key within it: it is a quarter of human reaction
    /// time, about 200 ms. It runs from the latest input, though, and a
    /// person's own key releases count: after Cmd-V, from Cmd's release.
    public static let window: Duration = .milliseconds(50)

    /// What reads a read's input, which decides whether Return and Tab
    /// pass while guarding.
    public enum Reader: Sendable {
        /// The shown window, or the wait before its first frame or for a
        /// new one. A paste types Return and Tab into it anyway, so they
        /// pass.
        case window

        /// The picker or the help, which take Return to choose or close,
        /// or the probe, whose leftover may go to the picker. A paste's
        /// own line breaks do nothing there, so Return and Tab are
        /// dropped.
        case menu
    }

    /// Modifiers that make a key a shortcut a paste can't type: Option,
    /// Control and Command, and Hyper and Meta, which Macs lack.
    private static let shortcutModifiers: KeyModifiers = [
        .alt, .control, .superKey, .hyper, .meta,
    ]

    /// When the read holding the latest paste's end arrived, or the latest
    /// read since while guarding; nil before any paste ended.
    private var endedAt: Duration?

    /// When the latest read arrived.
    private var readAt = Duration.zero

    /// A guard with no paste ended yet.
    public init() {}

    /// What may pass of `inputs`, parsed from a read that arrived at
    /// `time`, in order. A read while guarding, even one of no input,
    /// guards for `window` from its arrival.
    public mutating func read(
        _ inputs: [TerminalInput], at time: Duration, for reader: Reader
    ) -> [TerminalInput] {
        readAt = time
        if isGuarding {
            endedAt = time
        }
        return admitted(inputs, for: reader)
    }

    /// What may pass of `inputs`, which the parser's `flush()` released.
    /// Their bytes came with the latest read, so they are judged at its
    /// time, not the flush's: a lone ESC right behind a paste comes out
    /// only once the parser's timeout is over.
    public mutating func flushed(_ inputs: [TerminalInput], for reader: Reader) -> [TerminalInput] {
        admitted(inputs, for: reader)
    }

    /// Whether the latest read arrived within `window` of a paste's end,
    /// or of a read after it while guarding.
    private var isGuarding: Bool {
        guard let endedAt else {
            return false
        }

        return readAt - endedAt < Self.window
    }

    private mutating func admitted(
        _ inputs: [TerminalInput], for reader: Reader
    ) -> [TerminalInput] {
        var admitted: [TerminalInput] = []
        for input in inputs {
            if input == .paste(.ended) {
                endedAt = readAt
            }
            if isGuarding && !Self.pasteCouldSend(input, to: reader) {
                continue
            }

            admitted.append(input)
        }
        return admitted
    }

    /// Whether `input` passes to `reader` while guarding: text, Return
    /// and Tab for the window, or input that types nothing.
    private static func pasteCouldSend(_ input: TerminalInput, to reader: Reader) -> Bool {
        switch input {
        case .key(let press):
            return pasteCouldType(press, to: reader)
        case .mouse:
            return false
        case .paste, .focus, .graphicsReply, .deviceAttributes, .statusReport, .cellSize,
            .keyboardFlags, .modeReport:
            return true
        }
    }

    /// Whether `press` types text, or Return or Tab without Shift for the
    /// window, or only lets go of a key, with no Option, Control or
    /// Command. Caps Lock and Num Lock don't count.
    private static func pasteCouldType(_ press: KeyPress, to reader: Reader) -> Bool {
        let held = press.modifiers.subtracting(.locks)
        guard held.isDisjoint(with: shortcutModifiers) else {
            return false
        }
        if press.action == .release {
            return true
        }

        switch press.key {
        case .character:
            return true
        case .named(.enter), .named(.tab):
            return reader == .window && held.isEmpty
        case .named, .function, .modifier, .unmapped:
            return false
        }
    }
}
