import Foundation
import Testing

@testable import SashwireCore

/// A paste whose text holds the end marker, so the paste ends early: the
/// terminal's start, `x`, then the marker from the text. What follows is
/// read as input, not as the paste's text.
private let endedEarly = "\u{1B}[200~x\u{1B}[201~"

/// What `endedEarly` parses to.
private let pasted = #"paste start | paste "x" | paste end"#

/// Cmd-Q as a Kitty key.
private let commandQ = "\u{1B}[113;9u"

/// Each reader the guard can judge for.
private let readers: [PasteGuard.Reader] = [.window, .menu]

/// A parser and a paste guard fed as ShowFlow feeds them: each read with
/// the time it arrived, and the parser's flush once its wait is over, for
/// the shown window.
private struct GuardedReads {
    private var parser = TerminalInputParser()
    private var pasteGuard = PasteGuard()

    /// What passes of `text`, read `milliseconds` into the run.
    mutating func read(_ text: String, at milliseconds: Int) -> String {
        let inputs = parser.feed(Data(text.utf8))
        let passed = pasteGuard.read(inputs, at: .milliseconds(milliseconds), for: .window)
        return InputNotation.describe(passed)
    }

    /// What passes of what the parser's flush releases.
    mutating func flush() -> String {
        InputNotation.describe(pasteGuard.flushed(parser.flush(), for: .window))
    }
}

/// What passes for `reader` of `text` read in the same read as
/// `endedEarly`, after the paste's end; flushed, as ShowFlow flushes, if
/// the parser waits.
private func behindPaste(_ text: String, for reader: PasteGuard.Reader) -> String {
    var parser = TerminalInputParser()
    var pasteGuard = PasteGuard()
    let bytes = Data((endedEarly + text).utf8)
    var passed = pasteGuard.read(parser.feed(bytes), at: .zero, for: reader)
    if parser.flushDelay != nil {
        passed += pasteGuard.flushed(parser.flush(), for: reader)
    }
    return InputNotation.describe(Array(passed.drop { $0 != .paste(.ended) }.dropFirst()))
}

// A paste whose text holds `ESC[201~` ends there, and the rest of its
// text is read as input (CAS-98). For a moment after a paste ends, the
// guard drops what a paste couldn't type (CAS-99).
@Suite("Paste guard", .timeLimit(.minutes(1)))
struct PasteGuardTests {
    @Test("the window is 50 ms")
    func window() {
        #expect(PasteGuard.window == .milliseconds(50))
    }

    @Test("before any paste ends, everything passes")
    func noPasteNoGuard() {
        var reads = GuardedReads()

        #expect(
            reads.read(commandQ + "\u{1B}[<0;10;20M\u{1B}", at: 0)
                == "press q+super | mouse press left 10,20")
        #expect(reads.flush() == "tap escape")
    }

    @Test(
        "right after a paste ends, input a paste couldn't type is dropped",
        arguments: [
            // Keys with Cmd, Ctrl or Option, the prefix (Ctrl-]) among them.
            commandQ, "\u{1B}[99;5u", "\u{3}", "\u{1D}", "\u{1B}[93;5u", "\u{1B}b",
            "\u{1B}[97;3u", "\u{1B}[97;9:3u", "\u{1B}[97;17u", "\u{1B}[97;33u",
            // Arrows, function, editing and modifier keys.
            "\u{1B}[A", "\u{1B}[1;2D", "\u{1B}OP", "\u{1B}[15~", "\u{1B}[3~", "\u{1B}[5~",
            "\u{1B}[57444;9u", "\u{1B}[57441;2u", "\u{1B}[57358u",
            // Escape, Backspace, and Return or Tab with Shift.
            "\u{1B}", "\u{1B}[27u", "\u{7F}", "\u{1B}[127u", "\u{1B}[13;2u", "\u{1B}[Z",
            // The mouse.
            "\u{1B}[<0;10;20M", "\u{1B}[<0;10;20m", "\u{1B}[<35;10;20M", "\u{1B}[<65;10;20M",
        ],
        readers
    )
    func dropped(text: String, reader: PasteGuard.Reader) {
        #expect(behindPaste(text, for: reader) == "-")
    }

    // A paste types Return and Tab into the window anyway (Known limit 8),
    // so there they pass. The picker and the help take Return to choose,
    // or to close, where a paste's own line breaks do nothing.
    @Test(
        "right after a paste ends, Return and Tab pass to the window, not to the picker or the help",
        arguments: ["\r", "\u{1B}[13u", "\t", "\u{1B}[9u"],
        [(PasteGuard.Reader.window, true), (.menu, false)]
    )
    func returnAndTab(text: String, reader: (PasteGuard.Reader, passes: Bool)) {
        #expect(behindPaste(text, for: reader.0) == (reader.passes ? parse(text) : "-"))
    }

    @Test(
        "right after a paste ends, text passes",
        arguments: [
            "ab", "A", "é", " ", "\u{1B}[97;;97u", "\u{1B}[97;2;65u", "\u{1B}[97;65u",
            "\u{1B}[97;1:2u",
        ],
        readers
    )
    func typable(text: String, reader: PasteGuard.Reader) {
        #expect(behindPaste(text, for: reader) == parse(text))
    }

    // A Cmd let go right after Cmd-V must be seen, or the next click
    // would still have Command. A release only lets go of a key.
    @Test(
        "right after a paste ends, a release without Cmd, Ctrl or Option passes",
        arguments: ["\u{1B}[57444;1:3u", "\u{1B}[57441;1:3u", "\u{1B}[1;1:3A", "\u{1B}[97;2:3u"],
        readers
    )
    func releases(text: String, reader: PasteGuard.Reader) {
        #expect(behindPaste(text, for: reader) == parse(text))
    }

    @Test(
        "right after a paste ends, pastes, focus changes and replies pass",
        arguments: [
            "\u{1B}[200~y\u{1B}[201~", "\u{1B}[O", "\u{1B}[I", "\u{1B}[0n", "\u{1B}[6;20;10t",
            "\u{1B}_Gi=31;OK\u{1B}\\", "\u{1B}[?62c", "\u{1B}[?31u", "\u{1B}[?1016;2$y",
        ],
        readers
    )
    func notKeys(text: String, reader: PasteGuard.Reader) {
        #expect(behindPaste(text, for: reader) == parse(text))
    }

    // Invalid UTF-8 in a paste's text is U+FFFD (CAS-97), so a marker it
    // splits stays text. The paste ends at the terminal's own end, which
    // the parser matches on raw bytes, so that is where the guard starts.
    @Test("a marker split by invalid UTF-8 stays text, and Cmd-Q behind the real end is dropped")
    func splitMarkerStaysText() {
        var parser = TerminalInputParser()
        var pasteGuard = PasteGuard()
        let split = Array("\u{1B}[20".utf8) + [0xF2, 0xAB] + Array("1~".utf8)
        let bytes = Array("\u{1B}[200~".utf8) + split + Array("\u{1B}[201~\(commandQ)".utf8)
        let passed = pasteGuard.read(parser.feed(Data(bytes)), at: .zero, for: .window)

        let text = String(reflecting: "\u{1B}[20\u{FFFD}1~")
        #expect(InputNotation.describe(passed) == "paste start | paste \(text) | paste end")
    }

    // A long paste comes in several reads, and the network can hold one
    // back.
    @Test(
        "a read that arrives after the paste's end is guarded until the window is over",
        arguments: [(5, "-"), (49, "-"), (50, "press q+super"), (1_000, "press q+super")]
    )
    func laterRead(milliseconds: Int, passed: String) {
        var reads = GuardedReads()

        #expect(reads.read(endedEarly, at: 0) == pasted)
        #expect(reads.read(commandQ, at: milliseconds) == passed)
    }

    // A paste can pad its rest with bytes the parser makes no input of,
    // an OSC string here, to push a key past the window. Any read while
    // guarding keeps the guard up: it ends once no read came for the
    // window.
    @Test(
        "reads keep the guard up until none came for the window",
        arguments: [(100, "-"), (139, "-"), (140, "press q+super")]
    )
    func paddedRest(milliseconds: Int, passed: String) {
        var reads = GuardedReads()
        let pad = String(repeating: "A", count: 1_000)

        #expect(reads.read(endedEarly + "\u{1B}]0;" + pad, at: 0) == pasted)
        for time in stride(from: 15, through: 75, by: 15) {
            #expect(reads.read(pad, at: time) == "-")
        }
        #expect(reads.read(pad + "\u{7}", at: 90) == "-")
        #expect(reads.read(commandQ, at: milliseconds) == passed)
    }

    @Test("a key split across reads is judged when its last byte arrives")
    func splitKey() {
        var reads = GuardedReads()

        #expect(reads.read(endedEarly + "\u{1B}[113;", at: 0) == pasted)
        #expect(reads.read("9u", at: 5) == "-")
    }

    @Test("a paste that starts in the window is still a paste, and its end starts a new window")
    func pasteInWindow() {
        var reads = GuardedReads()
        _ = reads.read(endedEarly, at: 0)

        #expect(
            reads.read("\u{1B}[200~y\u{1B}[201~", at: 30) == #"paste start | paste "y" | paste end"#
        )
        #expect(reads.read(commandQ, at: 70) == "-")
    }

    // ShowFlow flushes once `flushDelay` has passed, so a lone ESC right
    // behind a paste comes out 50 ms after it arrived.
    @Test(
        "what a flush releases is judged when its bytes arrived",
        arguments: [(0, "-"), (50, "tap escape")]
    )
    func flushed(milliseconds: Int, passed: String) {
        var reads = GuardedReads()
        _ = reads.read(endedEarly, at: 0)

        #expect(reads.read("\u{1B}", at: milliseconds) == "-")
        #expect(reads.flush() == passed)
    }
}
