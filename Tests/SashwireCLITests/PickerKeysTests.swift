import Foundation
import SashwireCore
import Testing

@testable import SashwireCLI

// Bytes are written as the terminal sends them; a comment names the
// fixture row (file and label) each comes from, when one has it.
@Suite("Picker keys", .timeLimit(.minutes(1)))
struct PickerKeysTests {
    // Bytes, and the commands they make.
    private typealias KeyCase = (bytes: String, commands: [PickerCommand])

    // A cell of 10 × 20 pixels.
    private static let cell = CellSize(width: 10, height: 20)

    private static let legacyKeys: [KeyCase] = [
        // ghostty-1.4.0-macos-legacy.tsv "a", "shift+a", "space".
        ("a", [.type("a")]),
        ("A", [.type("A")]),
        (" ", [.type(" ")]),
        // Plain q is a letter in the picker.
        ("q", [.type("q")]),
        // ghostty-1.4.0-macos-legacy.tsv "backspace".
        ("\u{7F}", [.deleteBackward]),
        // Ctrl-U, Ctrl-P, Ctrl-N.
        ("\u{15}", [.clearQuery]),
        ("\u{10}", [.move(-1)]),
        ("\u{0E}", [.move(1)]),
        // ghostty-1.4.0-macos-legacy.tsv "up", "page down", "home".
        ("\u{1B}[A", [.move(-1)]),
        ("\u{1B}[B", [.move(1)]),
        ("\u{1B}[5~", [.pageUp]),
        ("\u{1B}[6~", [.pageDown]),
        ("\u{1B}[H", [.first]),
        ("\u{1B}[F", [.last]),
        // ghostty-1.4.0-macos-legacy.tsv "enter", "escape alone, then the
        // timeout", "ctrl+c".
        ("\u{0D}", [.choose]),
        ("\u{1B}", [.back]),
        ("\u{03}", [.interrupt]),
        // ghostty-1.4.0-macos-legacy.tsv "ctrl+a", "option+a", "tab".
        ("\u{01}", []),
        ("\u{1B}a", []),
        ("\u{09}", []),
    ]

    private static let kittyKeys: [KeyCase] = [
        // ghostty-1.4.0-macos-kitty.tsv "a with its text", "shift+a,
        // alternate key A", "a up".
        ("\u{1B}[97;;97u", [.type("a")]),
        ("\u{1B}[97:65;2;65u", [.type("A")]),
        ("\u{1B}[97;1:3u", []),
        // ghostty-1.4.0-macos-kitty.tsv "enter down, up", "backspace down,
        // up", "up down, up", "page down down, up".
        ("\u{1B}[13u\u{1B}[13;1:3u", [.choose]),
        ("\u{1B}[127u\u{1B}[127;1:3u", [.deleteBackward]),
        ("\u{1B}[1;1:1A\u{1B}[1;1:3A", [.move(-1)]),
        ("\u{1B}[6~\u{1B}[6;1:3~", [.pageDown]),
        // Down pressed, repeated, released: the repeat acts as a press.
        ("\u{1B}[1;1:1B\u{1B}[1;1:2B\u{1B}[1;1:3B", [.move(1), .move(1)]),
        ("\u{1B}[27u", [.back]),
        // Esc pressed, repeated, released: a held Esc goes back once.
        ("\u{1B}[27u\u{1B}[27;1:2u\u{1B}[27;1:3u", [.back]),
        // Enter pressed, repeated, released: a held Enter chooses once, so
        // it can't answer the ask its press opened.
        ("\u{1B}[13u\u{1B}[13;1:2u\u{1B}[13;1:3u", [.choose]),
        // ghostty-1.4.0-macos-kitty.tsv "ctrl+c".
        ("\u{1B}[99;5u", [.interrupt]),
        // Ctrl-U, alone and with Caps Lock on.
        ("\u{1B}[117;5u", [.clearQuery]),
        ("\u{1B}[117;69u", [.clearQuery]),
        // ghostty-1.4.0-macos-kitty.tsv "option+a"; Cmd-A.
        ("\u{1B}[97;3u", []),
        ("\u{1B}[97;9u", []),
        // ghostty-1.4.0-macos-kitty.tsv "left shift down", "focus out",
        // "focus in".
        ("\u{1B}[57441;2u\u{1B}[O\u{1B}[I", []),
    ]

    private static let legacyPrefix: [KeyCase] = [
        ("\u{1D}q", [.quit]),
        ("\u{1D}Q", [.quit]),
        ("\u{1D}?", [.help]),
        ("\u{1D}w", []),
        ("\u{1D}x", []),
        ("\u{1D}\u{1B}[A", []),
        ("\u{1D}\u{1D}", []),
        // The prefix took a; the q after it is a letter again.
        ("\u{1D}aq", [.type("q")]),
        // Ctrl-C interrupts with the prefix armed too.
        ("\u{1D}\u{03}", [.interrupt]),
    ]

    private static let kittyPrefix: [KeyCase] = [
        // ghostty-1.4.0-macos-kitty.tsv "prefix ctrl+], then tab, q and
        // space": the tab after the prefix is its key; q and space type.
        (
            "\u{1B}[93;5u\u{1B}[93;5:3u\u{1B}[57442;1:3u\u{1B}[9u\u{1B}[9;1:3u"
                + "\u{1B}[113;;113u\u{1B}[32;;32u\u{1B}[113;1:3u\u{1B}[32;1:3u",
            [.type("q"), .type(" ")]
        ),
        ("\u{1B}[93;5u\u{1B}[113;;113u", [.quit]),
        // Shift-/, as Kitty reports it.
        ("\u{1B}[93;5u\u{1B}[47:63;2;63u", [.help]),
        ("\u{1B}[93;5u\u{1B}[119;;119u", []),
    ]

    // What fresh picker keys make of `bytes`, read in one piece, then a
    // stall, so a lone ESC is Escape.
    private static func commands(
        _ bytes: String, _ keyboard: KeyboardProtocol = .legacy,
        mouse: MouseEncoding = .cells, cell: CellSize = cell
    ) -> [PickerCommand] {
        commands([.bytes(bytes), .stall], keyboard, mouse: mouse, cell: cell)
    }

    // What fresh picker keys make of `pieces`: each piece of bytes read in
    // one go, each stall ended by the parser's `flush()`.
    private static func commands(
        _ pieces: [TerminalPiece], _ keyboard: KeyboardProtocol,
        mouse: MouseEncoding = .cells, cell: CellSize = cell
    ) -> [PickerCommand] {
        var parser = TerminalInputParser()
        var keys = PickerKeys(modes: InputModes(keyboard: keyboard, mouse: mouse))
        var inputs: [TerminalInput] = []
        for piece in pieces {
            switch piece {
            case .bytes(let bytes):
                inputs += parser.feed(Data(bytes.utf8))
            case .stall:
                inputs += parser.flush()
            }
        }
        return inputs.flatMap { keys.commands(for: $0, cell: cell) }
    }

    // Checks each case with fresh keys in `keyboard`'s protocol.
    private static func check(_ cases: [KeyCase], _ keyboard: KeyboardProtocol) {
        for (bytes, expected) in cases {
            #expect(commands(bytes, keyboard) == expected, "\(bytes.debugDescription)")
        }
    }

    @Test(
        "keys map to picker commands in legacy and Kitty modes",
        arguments: [KeyboardProtocol.legacy, .kitty]
    )
    func keyMap(keyboard: KeyboardProtocol) {
        Self.check(keyboard == .legacy ? Self.legacyKeys : Self.kittyKeys, keyboard)
    }

    @Test(
        "prefix q quits and prefix ? helps; other prefix keys do nothing",
        arguments: [KeyboardProtocol.legacy, .kitty]
    )
    func prefixInPicker(keyboard: KeyboardProtocol) {
        Self.check(keyboard == .legacy ? Self.legacyPrefix : Self.kittyPrefix, keyboard)
    }

    // Real keys arrive as CSI sequences in Kitty mode, so a tap there is
    // what a stall left behind, unless it is typed text or a Ghostty
    // keybind (InputForwarderTests, "in Kitty mode what a stall leaves
    // behind is never typed").
    @Test("in Kitty mode what a stall leaves behind does nothing; a real Esc still goes back")
    func stalledKittyTaps() {
        // A timed-out ESC, and a key split by a stall: its tail is taps 7
        // and u.
        #expect(Self.commands([.bytes("\u{1B}"), .stall], .kitty) == [])
        #expect(Self.commands([.bytes("\u{1B}[97;;9"), .stall, .bytes("7u")], .kitty) == [])

        // The prefix, a mouse report split by a stall (taps 0 and M), then
        // q: the tail never reaches the prefix, so q quits.
        let prefixThenTail: [TerminalPiece] = [
            .bytes("\u{1B}[93;5u\u{1B}[<0;400;25"), .stall, .bytes("0M\u{1B}[113;;113u"),
        ]
        #expect(Self.commands(prefixThenTail, .kitty) == [.quit])

        // Kitty's Esc key, and ESC in legacy mode, go back.
        #expect(Self.commands("\u{1B}[27u", .kitty) == [.back])
        #expect(Self.commands([.bytes("\u{1B}"), .stall], .legacy) == [.back])

        // Text an input method types arrives as a tap, and is typed.
        #expect(Self.commands("é", .kitty) == [.type("é")])
    }

    @Test("a click and the wheel become choose and move")
    func mouse() {
        // Cells are 1-based: row 5 is screen row 4. 0, which a terminal
        // shouldn't send, counts as 1.
        #expect(Self.commands("\u{1B}[<0;12;5M\u{1B}[<0;12;5m") == [.click(row: 4)])
        #expect(Self.commands("\u{1B}[<0;12;0M") == [.click(row: 0)])

        // Pixels are 0-based, `cell` rows of 20 pixels.
        let pixels = ["\u{1B}[<0;400;0M", "\u{1B}[<0;400;19M", "\u{1B}[<0;400;45M"]
        #expect(
            pixels.flatMap { Self.commands($0, mouse: .pixels) }
                == [.click(row: 0), .click(row: 0), .click(row: 2)])
        #expect(
            Self.commands("\u{1B}[<0;400;45M", mouse: .pixels, cell: CellSize(width: 0, height: 0))
                == [])

        // ghostty-1.4.0-macos-mouse.tsv "wheel up", "wheel down", "wheel
        // left".
        #expect(Self.commands("\u{1B}[<64;1492;844M") == [.move(-1)])
        #expect(Self.commands("\u{1B}[<65;180;1176M") == [.move(1)])
        #expect(Self.commands("\u{1B}[<66;1492;844M") == [])

        // The right button, and a drag with the left one held.
        #expect(Self.commands("\u{1B}[<2;12;5M\u{1B}[<2;12;5m") == [])
        #expect(Self.commands("\u{1B}[<32;12;6M") == [])
    }

    @Test("a paste types into the filter without control characters")
    func pasteTypes() {
        // xterm-spec.tsv "paste with control bytes", "paste holding an
        // escape sequence and the prefix", "paste holding ctrl+c", with a
        // CRLF and a line separator added.
        let pasted = "a\tb\r\nc\u{1B}[Ax\u{1D}q\u{03}\u{2028}d"
        #expect(Self.commands("\u{1B}[200~\(pasted)\u{1B}[201~") == [.type("abc[Axqd")])
        #expect(Self.commands("\u{1B}[200~\r\n\u{1B}[201~") == [])

        // Pasted text never reaches the prefix, so a paste disarms it: the
        // q after the paste is a letter.
        #expect(Self.commands("\u{1D}\u{1B}[200~x\u{1B}[201~q") == [.type("x"), .type("q")])
    }
}
