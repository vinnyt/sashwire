import Foundation
import Testing

@testable import SashwireCore

/// How long a new parser fed `text` waits for more; `nil` if nothing waits.
private func waits(after text: String) -> Duration? {
    var parser = TerminalInputParser()
    _ = parser.feed(Data(text.utf8))
    return parser.flushDelay
}

/// A graphics OK, a cell size, keyboard flags, a mode report and DA1, back
/// to back.
private let fiveReplies =
    "\u{1B}_Gi=31;OK\u{1B}\\\u{1B}[6;20;10t\u{1B}[?31u\u{1B}[?1016;1$y\u{1B}[?62c"

/// One of each kind of input, back to back: a Kitty key, an SGR mouse
/// report, focus out and in, a paste holding a UTF-8 character, and the
/// five replies.
private let mixedInput =
    "\u{1B}[97;;97u\u{1B}[<0;326;1508M\u{1B}[O\u{1B}[I\u{1B}[200~hé\u{1B}[201~" + fiveReplies

/// ETX (Ctrl-C), CAN and SUB.
private let abortBytes: [UInt8] = [0x03, 0x18, 0x1A]

/// Sequences left open, one of each kind.
private let openSequences = [
    "\u{1B}", "\u{1B}[1;", "\u{1B}O", "\u{1B}_Gi=31;OK", "\u{1B}]0;t", "\u{1B}P>|x",
    "\u{1B}_G\u{1B}",
]

// The terminal sends keys, mouse reports and replies on one stream. The
// parser frames every sequence once, and never hangs or holds more than
// the limit, whatever arrives.
@Suite("Terminal input parser", .timeLimit(.minutes(1)))
struct TerminalInputParserTests {
    @Test("an unfinished sequence holds at most 256 bytes")
    func limit() {
        #expect(TerminalInputParser.maxSequenceBytes == 256)
    }

    @Test("a reply message keeps only printable ASCII")
    func replyKeepsPrintableASCII() {
        #expect(parse("\u{1B}_Gi=31;O\u{7}K\u{1B}\\") == #"graphics 31 "OK""#)
    }

    @Test(
        "a graphics reply without a valid image id is discarded",
        arguments: ["i=abc", "i=99999999999", "p=1", "i=0"]
    )
    func badImageIDDiscarded(keys: String) {
        #expect(parse("\u{1B}_G\(keys);OK\u{1B}\\") == "-")
    }

    @Test(
        "cell sides of 1 to 1024 pixels are kept, others discarded",
        arguments: [
            ("\u{1B}[6;1024;1t", "cell 1x1024"),
            ("\u{1B}[6;1;1024t", "cell 1024x1"),
            ("\u{1B}[6;0;10t", "-"),
            ("\u{1B}[6;20;0t", "-"),
            ("\u{1B}[6;1025;10t", "-"),
            ("\u{1B}[6;20;1025t", "-"),
        ]
    )
    func cellSizeBounds(reply: String, expected: String) {
        #expect(parse(reply) == expected)
    }

    @Test(
        "every DECRPM setting is named",
        arguments: [
            ("0", "notRecognized"), ("1", "set"), ("2", "reset"), ("3", "permanentlySet"),
            ("4", "permanentlyReset"), ("5", nil),
        ]
    )
    func modeReportSettings(value: String, name: String?) {
        let expected = name.map { "mode 1016 \($0)" } ?? "-"
        #expect(parse("\u{1B}[?1016;\(value)$y") == expected)
    }

    @Test(
        "numbers are ASCII digits, at most 9 of them",
        arguments: [
            ("\u{1B}[?999999999u", "kbd-flags 999999999"),
            ("\u{1B}[?1000000000u", "-"),
            ("\u{1B}_Gi=999999999;OK\u{1B}\\", #"graphics 999999999 "OK""#),
            ("\u{1B}_Gi=1000000000;OK\u{1B}\\", "-"),
            ("\u{1B}[?+31u", "-"),
            ("\u{1B}[?u", "-"),
        ]
    )
    func numbersHaveNineDigits(reply: String, expected: String) {
        #expect(parse(reply) == expected)
    }

    @Test("a status report, the answer to DSR 5, is read")
    func statusReport() {
        #expect(parse("x\u{1B}[0n") == #"tap x "x" | status"#)
    }

    @Test(
        "a malformed reply is discarded",
        arguments: [
            "\u{1B}_xyz\u{1B}\\",  // APC that isn't graphics
            "\u{1B}_Gi=31\u{1B}\\",  // no message
            "\u{1B}[c",  // CSI c without `?`
            "\u{1B}[?6:2c",  // DA1 with a sub-parameter
            "\u{1B}[4;20;10t",  // window size, not cell size
            "\u{1B}[6;20t",  // missing width
            "\u{1B}[6;20;10;5t",  // extra field
            "\u{1B}[?31;1u",  // keyboard flags with a second field
            "\u{1B}[1016;1$y",  // mode report without `?`
            "\u{1B}[?1016$y",  // mode report without a setting
            "\u{1B}[?1016;1;2$y",  // mode report with an extra field
            "\u{1B}[?1016;1y",  // mode report without `$`
            "\u{1B}[3n",  // status: malfunction
            "\u{1B}[?0n",  // status with `?`
            "\u{1B}[0;1n",  // status with an extra field
        ]
    )
    func malformedRepliesDiscarded(reply: String) {
        #expect(parse(reply) == "-")
    }

    @Test("an APC longer than the limit is discarded and never held whole")
    func oversizeAPCDiscarded() {
        let bytes = Data(("\u{1B}_G" + String(repeating: "q", count: 300) + "\u{1B}\\").utf8)
        var parser = TerminalInputParser()
        var output: [TerminalInput] = []

        for byte in bytes {
            output += parser.feed(Data([byte]))
            #expect(parser.pendingByteCount <= TerminalInputParser.maxSequenceBytes)
        }
        output += parser.flush()

        #expect(InputNotation.describe(output) == "-")
    }

    @Test("a CSI longer than the limit is discarded, even if it would parse")
    func oversizeCSIDiscarded() {
        #expect(parse("\u{1B}[?62" + String(repeating: ";1", count: 150) + "c") == "-")
    }

    // "Gi=31;" is 6 bytes, so 250 message bytes fill the limit exactly.
    @Test("an APC exactly at the limit is parsed")
    func apcAtLimitParsed() {
        let message = String(repeating: "K", count: 250)
        #expect(parse("\u{1B}_Gi=31;\(message)\u{1B}\\") == "graphics 31 \"\(message)\"")
    }

    @Test("an APC one byte over the limit is discarded")
    func apcOverLimitDiscarded() {
        let message = String(repeating: "K", count: 251)
        #expect(parse("\u{1B}_Gi=31;\(message)\u{1B}\\") == "-")
    }

    // DA1 takes any digits and `;`, so its parameters can be any length.
    @Test(
        "a CSI exactly at the limit is parsed; one byte over is discarded",
        arguments: [(256, "da1"), (257, "-")]
    )
    func csiAtLimit(parameterBytes: Int, expected: String) {
        let numbers = String(String(repeating: "1;", count: 128).prefix(parameterBytes - 1))
        #expect(parse("\u{1B}[?\(numbers)c") == expected)
    }

    // Only APC replies are read, so OSC and DCS are skipped unbuffered.
    @Test(
        "an OSC or DCS far past the limit holds nothing and ends at its terminator",
        arguments: [
            ("\u{1B}]0;", "\u{7}"), ("\u{1B}]0;", "\u{1B}\\"), ("\u{1B}P", "\u{1B}\\"),
        ]
    )
    func longStringSkipped(opener: String, terminator: String) {
        let bytes = Data((opener + String(repeating: "x", count: 4_096) + terminator + "q").utf8)
        var parser = TerminalInputParser()
        var output: [TerminalInput] = []

        for start in stride(from: 0, to: bytes.count, by: 512) {
            output += parser.feed(bytes[start..<min(start + 512, bytes.count)])
            #expect(parser.pendingByteCount == 0)
        }

        #expect(InputNotation.describe(output) == #"tap q "q""#)
    }

    @Test(
        "ESC inside a sequence abandons it and starts the next one",
        arguments: [
            ("\u{1B}[12\u{1B}[6;20;10t", "cell 10x20"),
            ("\u{1B}_Gi=31;x\u{1B}[?62c", "da1"),
        ]
    )
    func escapeAbandonsSequence(input: String, expected: String) {
        #expect(parse(input) == expected)
    }

    // A lone ESC is left out: there ESC CAN and ESC SUB are keys
    // (`escapeKeys`), and only Ctrl-C ends it (`escapeThenCtrlC`).
    @Test(
        "Ctrl-C, CAN and SUB end any sequence past its introducer",
        arguments: openSequences.filter { $0 != "\u{1B}" }, abortBytes
    )
    func abortBytesEndSequences(opener: String, abort: UInt8) {
        var parser = TerminalInputParser()
        _ = parser.feed(Data(opener.utf8) + [abort])

        #expect(parser.flushDelay == nil)
        #expect(parser.pendingByteCount == 0)
    }

    // A second ESC, also after `ESC O`, starts a sequence of its own.
    @Test(
        "an open sequence waits for more",
        arguments: openSequences + ["\u{1B}\u{1B}", "\u{1B}O\u{1B}"]
    )
    func openSequenceWaits(opener: String) {
        #expect(waits(after: opener) == .milliseconds(50))
    }

    @Test(
        "a sequence ends at its last byte",
        arguments: [
            "\u{1B}[5n",  // CSI at its final byte
            "\u{1B}[1\u{0D}",  // CSI at a byte that can't be in one
            "\u{1B}OP",  // SS3 after one byte
            "\u{1B}]0;t\u{7}",  // OSC at BEL
            "\u{1B}]0;t\u{1B}\\",  // OSC at ST
            "\u{1B}Pxyz\u{1B}\\",  // DCS at ST
            "\u{1B}_Gi=31\u{1B}\\",  // APC at ST
            "\u{1B}q",  // ESC that starts no sequence
        ]
    )
    func sequenceEnds(input: String) {
        #expect(waits(after: input) == nil)
    }

    @Test(
        "input split anywhere decodes the same as in one piece",
        arguments: 0...mixedInput.utf8.count
    )
    func splitAnywhere(split: Int) {
        let bytes = Data(mixedInput.utf8)
        var parser = TerminalInputParser()
        let output = parser.feed(bytes.prefix(split)) + parser.feed(bytes.dropFirst(split))

        #expect(
            InputNotation.describe(output)
                == #"press a "a" | mouse press left 326,1508 | focus out | focus in | "#
                + #"paste start | paste "hé" | paste end | "#
                + #"graphics 31 "OK" | cell 10x20 | kbd-flags 31 | mode 1016 set | da1"#)
        #expect(parser.flushDelay == nil)
    }

    @Test("flushDelay is set while a sequence is open")
    func flushDelayTracksPending() {
        var parser = TerminalInputParser()
        #expect(parser.flushDelay == nil)

        _ = parser.feed(Data("\u{1B}[".utf8))
        #expect(parser.flushDelay == .milliseconds(50))

        _ = parser.flush()
        #expect(parser.flushDelay == nil)
    }

    @Test("a flood of parameters stays bounded, and the next reply still parses")
    func parameterFloodBounded() {
        let flood = Data(("\u{1B}[" + String(repeating: "1;", count: 1_000) + "u").utf8)
        var parser = TerminalInputParser()
        var output: [TerminalInput] = []

        for start in stride(from: 0, to: flood.count, by: 7) {
            output += parser.feed(flood[start..<min(start + 7, flood.count)])
            #expect(parser.pendingByteCount <= TerminalInputParser.maxSequenceBytes)
        }

        #expect(output.isEmpty)
        #expect(InputNotation.describe(parser.feed(Data("\u{1B}[?31u".utf8))) == "kbd-flags 31")
    }

    @Test("random bytes never grow the buffer past the limit")
    func randomBytesStayBounded() {
        let seed: UInt64 = 0xCA5E
        var random = InputRandom(seed: seed)
        var parser = TerminalInputParser()
        var remaining = 65_536

        while remaining > 0 {
            let chunk = random.bytes(min(random.int(in: 1...97), remaining))
            _ = parser.feed(chunk)
            #expect(
                parser.pendingByteCount <= TerminalInputParser.maxSequenceBytes, "\(seedNote(seed))"
            )
            remaining -= chunk.count
        }
        _ = parser.flush()

        #expect(parser.flushDelay == nil, "\(seedNote(seed))")
    }

    @Test(
        "cut or ESC-mutated fixture bytes never trap or leave anything waiting",
        arguments: InputFixtures.all()
    )
    func mutatedFixturesNeverTrap(_ fixture: InputFixture) {
        let bytes = fixture.bytes
        for index in bytes.indices {
            var mutated = bytes
            mutated[index] = 0x1B

            for variant in [bytes.prefix(upTo: index), mutated] {
                var parser = TerminalInputParser()
                _ = parser.feed(variant)
                _ = parser.flush()
                #expect(parser.flushDelay == nil, "byte \(index)")
            }
        }
    }
}
