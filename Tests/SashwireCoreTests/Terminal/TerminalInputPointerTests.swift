import Foundation
import Testing

@testable import SashwireCore

/// The text of every paste event in `inputs`, joined.
private func pastedText(_ inputs: [TerminalInput]) -> String {
    inputs.reduce(into: "") { text, input in
        if case .paste(.text(let piece)) = input {
            text += piece
        }
    }
}

private let pasteStart = Array("\u{1B}[200~".utf8)
private let pasteEnd = Array("\u{1B}[201~".utf8)

/// A paste of `xy`, start to end.
private let pasteOfXY = pasteStart + Array("xy".utf8) + pasteEnd

// Mouse reports, focus changes and bracketed pastes. Fixture rows hold the
// captured reports and the decoding rules; these pin a paste's streaming
// and bounds, and the edges of a report.
@Suite("Terminal input pointer, focus and paste", .timeLimit(.minutes(1)))
struct TerminalInputPointerTests {
    @Test("a paste's text streams out at the end of each read")
    func pasteStreamsAcrossReads() {
        var parser = TerminalInputParser()

        #expect(feed(&parser, esc("[200~ab")) == #"paste start | paste "ab""#)
        #expect(feed(&parser, "c" + esc("[20")) == #"paste "c""#)
        #expect(feed(&parser, "1~") == "paste end")
    }

    @Test("a paste split anywhere decodes as in one piece", arguments: 0...pasteOfXY.count)
    func pasteEndSplitAnywhere(split: Int) {
        var parser = TerminalInputParser()
        let output =
            parser.feed(Data(pasteOfXY.prefix(split)))
            + parser.feed(Data(pasteOfXY.dropFirst(split)))

        #expect(InputNotation.describe(output) == #"paste start | paste "xy" | paste end"#)
        #expect(parser.flushDelay == nil)
    }

    @Test("a paste holds back a character split across reads")
    func pasteHoldsPartialUTF8() {
        var parser = TerminalInputParser()

        #expect(feed(&parser, pasteStart + [0xC3]) == "paste start")
        #expect(feed(&parser, [0xA9] + pasteEnd) == #"paste "é" | paste end"#)
    }

    @Test("an open paste waits one second for more")
    func pasteWaitsOneSecond() {
        var parser = TerminalInputParser()
        _ = parser.feed(Data(pasteStart))

        #expect(parser.flushDelay == .seconds(1))
    }

    @Test("a 64 KiB paste fed in 4 KiB reads holds no more than the sequence limit")
    func bigPasteStaysBounded() {
        let typed = String(repeating: "x", count: 65_536)
        let bytes = pasteStart + Array(typed.utf8) + pasteEnd
        var parser = TerminalInputParser()
        var output: [TerminalInput] = []

        for start in stride(from: 0, to: bytes.count, by: 4_096) {
            output += parser.feed(Data(bytes[start..<min(start + 4_096, bytes.count)]))
            #expect(parser.pendingByteCount <= TerminalInputParser.maxSequenceBytes)
        }

        #expect(output.first == .paste(.started))
        #expect(output.last == .paste(.ended))
        #expect(pastedText(output) == typed)
    }

    // What waits at the timeout: the start of what looked like the end
    // marker, which is text after all, and a cut-off character, U+FFFD.
    @Test(
        "at the timeout an open paste emits what it holds, then ends",
        arguments: [
            (Array(esc("[20").utf8), #"paste "\u{1B}[20" | paste end"#),
            ([0xC3], "paste \"\u{FFFD}\" | paste end"),
            ([0xC3, 0x1B, 0x5B], "paste \"\u{FFFD}\\u{1B}[\" | paste end"),
        ] as [([UInt8], String)]
    )
    func pasteTimeoutEmitsHeld(held: [UInt8], expected: String) {
        var parser = TerminalInputParser()
        _ = parser.feed(Data(pasteStart + held))

        #expect(InputNotation.describe(parser.flush()) == expected)
        #expect(parser.flushDelay == nil)
        #expect(parser.pendingByteCount == 0)
    }

    @Test(
        "a paste keeps every whole character, controls included, and makes invalid UTF-8 U+FFFD",
        arguments: [
            ([0x61, 0xFF, 0x62], "a\u{FFFD}b"),  // never a UTF-8 byte
            ([0x80, 0x61], "\u{FFFD}a"),  // stray continuation byte
            ([0xC3, 0x61], "\u{FFFD}a"),  // cut off by ASCII
            ([0xED, 0xA0, 0x80, 0x61], "\u{FFFD}a"),  // surrogate
            ([0xE0, 0x80, 0x9B] + Array("[201~".utf8), "\u{FFFD}[201~"),  // overlong ESC
            ([0xF4, 0x90, 0x80, 0x80], "\u{FFFD}"),  // past U+10FFFF
            ([0xC0, 0x9B], "\u{FFFD}\u{FFFD}"),  // C0 is never a lead byte
            ([0xC3], "\u{FFFD}"),  // cut off by the end marker
            ([0xC3, 0x1B, 0x5B, 0xA9], "\u{FFFD}\u{1B}[\u{FFFD}"),  // cut off by ESC
            ([0x00, 0x18, 0x1A, 0x7F, 0xC2, 0x85], "\u{0}\u{18}\u{1A}\u{7F}\u{85}"),
            (pasteStart, "\u{1B}[200~"),  // a second start is text
            ([0x1B, 0x5B, 0x32, 0x30, 0x1B], "\u{1B}[20\u{1B}"),  // ESC cuts a marker off
        ] as [([UInt8], String)]
    )
    func pasteText(bytes: [UInt8], expected: String) {
        var parser = TerminalInputParser()
        let output = parser.feed(Data(pasteStart + bytes + pasteEnd))

        #expect(output.first == .paste(.started))
        #expect(output.last == .paste(.ended))
        #expect(pastedText(output) == expected)
    }

    // Fuzz seed 0x3353e35fccbb8799 (TerminalInputFuzzTests) mutates a
    // paste so its text holds `ESC [ 2 0 F2 AB 1 ~`. Dropping the
    // invalid F2 AB joined the bytes either side into the end
    // marker, as text of a paste still open (CAS-97).
    @Test("invalid UTF-8 inside an end marker can't join its pieces into text")
    func markerSplitByInvalidUTF8() throws {
        var random = InputRandom(seed: 0x3353_E35F_CCBB_8799)
        let paste = random.paste()
        let mutant = random.mutatedInput(paste.bytes)
        let split = Array(esc("[20").utf8) + [0xF2, 0xAB] + Array("1~".utf8)
        try #require(mutant.contains(split), "the seed no longer splits a marker")

        var parser = TerminalInputParser()
        let output = parser.feed(Data(mutant)) + parser.flush()

        #expect(!pastedText(output).utf8.contains(pasteEnd))
        #expect(pastedText(output).hasSuffix(esc("[20\u{FFFD}1~")))
        #expect(output.filter { $0 == .paste(.ended) }.count == 1)
        #expect(output.last == .paste(.ended))
    }

    @Test(
        "SGR mouse report edges",
        arguments: [
            (esc("[<0;999999;1M"), "mouse press left 999999,1"),
            (esc("[<0;0;0M"), "mouse press left 0,0"),
            (esc("[<0;000001;-999999M"), "mouse press left 1,0"),
            (esc("[<2;1;1m"), "mouse release right 1,1"),
            (esc("[<33;1;1M"), "mouse drag middle 1,1"),
            (esc("[<36;1;1M"), "mouse drag left+shift 1,1"),
            (esc("[<80;1;1M"), "mouse wheel up+ctrl 1,1"),
            (esc("[<127;1;1M"), "mouse wheel right+shift+alt+ctrl 1,1"),  // bit 64 wins
        ]
    )
    func mouseEdges(input: String, expected: String) {
        #expect(parse(input) == expected)
    }

    @Test(
        "malformed mouse and focus reports are dropped",
        arguments: [
            esc("[0;1;1M"),  // no `<`: not SGR
            esc("[<0;1M"),  // two fields
            esc("[<0;1;1;1M"),  // four fields
            esc("[<;1;1M"),  // no button code
            esc("[<0;;1M"),  // no x
            esc("[<0;1;-M"),  // a minus and no digits
            esc("[<0;1;--1M"),
            esc("[<0;1;1:2M"),  // a sub-field
            esc("[<-1;1;1M"),  // a negative button code
            esc("[<128;1;1M"),  // bit 128: buttons 8 and up
            esc("[<256;1;1M"),  // past bit 128 too
            esc("[<0;1;1234567m"),  // seven digits
            esc("[<0;-1234567;1M"),
            esc("[<66;1;1m"),  // a wheel has no release
            esc("[<0;1;1I"),  // not a mouse final
            esc("[1I"),  // focus takes no parameters
            esc("[?O"),
        ]
    )
    func malformedPointerDropped(input: String) {
        #expect(parse(input) == "-")
    }
}
