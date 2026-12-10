import Foundation
import Testing

@testable import SashwireCore

// Keys arrive as plain bytes, ESC + byte, legacy CSI and SS3 sequences, and
// Kitty's CSI u. Fixture rows hold real captures; these pin the edges.
@Suite("Terminal input keys", .timeLimit(.minutes(1)))
struct TerminalInputKeyTests {
    @Test("a UTF-8 character split across reads decodes once it is whole")
    func utf8SplitAcrossReads() {
        var parser = TerminalInputParser()

        #expect(feed(&parser, [0xC3]) == "-")
        #expect(parser.pendingByteCount == 1)
        #expect(parser.flushDelay == .milliseconds(50))

        #expect(feed(&parser, [0xA9]) == #"tap é "é""#)
    }

    @Test("an ESC and the rest of its sequence in two reads decode as one key")
    func escapeThenSequenceAcrossReads() {
        var parser = TerminalInputParser()

        #expect(feed(&parser, [0x1B]) == "-")
        #expect(feed(&parser, Array("[A".utf8)) == "press up")
    }

    @Test("the locks are Caps Lock and Num Lock, which aren't keys held")
    func locks() {
        #expect(KeyModifiers.locks == [.capsLock, .numLock])
    }

    @Test("a lone ESC is Escape once its time runs out")
    func escapeWaitsForTimeout() {
        var parser = TerminalInputParser()

        #expect(feed(&parser, [0x1B]) == "-")
        #expect(InputNotation.describe(parser.flush()) == "tap escape")
    }

    @Test(
        "Ctrl-C ends an open sequence and still counts as Ctrl-C",
        arguments: [
            esc("_\u{3}"),
            esc("P" + String(repeating: "x", count: 300) + "\u{3}"),
            esc("]0;t\u{3}"),
        ]
    )
    func ctrlCAbortsSequence(input: String) {
        #expect(parse(input) == "tap c+ctrl")
    }

    @Test("SUB ends an open sequence quietly")
    func subAbortsQuietly() {
        #expect(parse(esc("[1\u{1A}q")) == #"tap q "q""#)
    }

    @Test("ESC inside a CSI drops it and starts a new sequence")
    func escapeRestartsSequence() {
        #expect(parse(esc("[1\u{1B}[A")) == "press up")
    }

    @Test("a byte that can't be in a CSI ends it and is a key itself")
    func invalidByteEndsCSI() {
        #expect(parse(esc("[1\u{7F}")) == "tap backspace")
    }

    @Test(
        "plain control bytes are keys with ctrl",
        arguments: [
            ([0x18], "tap x+ctrl"),  // CAN outside a sequence is Ctrl-X
            ([0x1A], "tap z+ctrl"),  // SUB outside a sequence is Ctrl-Z
            ([0x01, 0x1A], "tap a+ctrl | tap z+ctrl"),
        ] as [([UInt8], String)]
    )
    func controlBytes(bytes: [UInt8], expected: String) {
        #expect(parse(bytes) == expected)
    }

    @Test(
        "UTF-8 is decoded strictly; what isn't valid is dropped",
        arguments: [
            ([0xE2, 0x82, 0xAC], #"tap € "€""#),
            ([0xC3, 0x61], #"tap a "a""#),  // cut off by ASCII
            ([0xE2, 0x82, 0x61], #"tap a "a""#),  // cut off after two bytes
            ([0xC3, 0x1B, 0x5B, 0x41], "press up"),  // cut off by ESC
            ([0xC3, 0x18], "tap x+ctrl"),  // CAN is Ctrl-X: no sequence is open
            ([0xC0, 0x80, 0x61], #"tap a "a""#),  // overlong lead
            ([0xE0, 0x80, 0x80, 0x61], #"tap a "a""#),  // overlong
            ([0xED, 0xA0, 0x80, 0x61], #"tap a "a""#),  // surrogate
            ([0xF4, 0x90, 0x80, 0x80, 0x61], #"tap a "a""#),  // past U+10FFFF
            ([0xF5, 0x61], #"tap a "a""#),  // never a lead byte
            ([0xFF, 0x61], #"tap a "a""#),
            ([0xC2, 0x85, 0x61], #"tap a "a""#),  // C1 control NEL
            ([0xE2, 0x82], "-"),  // cut off by the timeout
        ] as [([UInt8], String)]
    )
    func utf8Rules(bytes: [UInt8], expected: String) {
        #expect(parse(bytes) == expected)
    }

    @Test(
        "ESC and a byte that opens no sequence is that key with alt, no text",
        arguments: [
            (esc("\u{0D}"), "tap enter+alt"),
            (esc("\u{09}"), "tap tab+alt"),
            (esc("\u{7F}"), "tap backspace+alt"),
            (esc("\u{0}"), "tap space+alt+ctrl"),
            (esc(" "), "tap space+alt"),
            (esc("é"), "tap é+alt"),
            (esc("\u{18}"), "tap x+alt+ctrl"),  // no introducer yet: CAN is Ctrl-X
            (esc("\u{1A}"), "tap z+alt+ctrl"),  // and SUB is Ctrl-Z
        ]
    )
    func escapeKeys(input: String, expected: String) {
        #expect(parse(input) == expected)
    }

    @Test(
        "ESC ESC is Escape, and the second ESC starts again",
        arguments: [
            (esc("\u{1B}[A"), "tap escape | press up"),
            (esc("\u{1B}"), "tap escape | tap escape"),
        ]
    )
    func escapeEscape(input: String, expected: String) {
        #expect(parse(input) == expected)
    }

    @Test(
        "ESC and a byte that can't be a key drops both",
        arguments: [
            [0x1B, 0x80], [0x1B, 0xFF], [0x1B, 0xC2, 0x85],
        ] as [[UInt8]]
    )
    func escapeNonKeysDropped(bytes: [UInt8]) {
        #expect(parse(bytes) == "-")
    }

    @Test("Ctrl-C after a lone ESC is Ctrl-C, without alt")
    func escapeThenCtrlC() {
        #expect(parse(esc("\u{3}")) == "tap c+ctrl")
    }

    @Test(
        "after an introducer, CAN and SUB end the sequence quietly",
        arguments: [esc("[\u{18}q"), esc("O\u{1A}q"), esc("_\u{18}q"), esc("]\u{1A}q")]
    )
    func introducerThenAbort(input: String) {
        #expect(parse(input) == #"tap q "q""#)
    }

    @Test(
        "at the timeout, ESC and one introducer is alt and that byte; more is dropped",
        arguments: [
            (esc("_"), "tap _+alt"),
            (esc("]"), "tap ]+alt"),
            (esc("[1"), "-"),
            (esc("_G"), "-"),
            (esc("]0"), "-"),
            (esc("P1"), "-"),
            (esc("_\u{1B}"), "-"),
        ]
    )
    func timedOutSequences(input: String, expected: String) {
        #expect(parse(input) == expected)
    }

    @Test(
        "legacy CSI keys",
        arguments: [
            (esc("[B"), "press down"),
            (esc("[C"), "press right"),
            (esc("[F"), "press end"),
            (esc("[Q"), "press F2"),
            (esc("[S"), "press F4"),
            (esc("[1A"), "press up"),
            (esc("[1;5:2A"), "repeat up+ctrl"),
            (esc("[1;256B"), "press down+shift+alt+ctrl+super+hyper+meta+capsLock+numLock"),
            (esc("[1~"), "press home"),
            (esc("[5~"), "press pageUp"),
            (esc("[8~"), "press end"),
            (esc("[11~"), "press F1"),
            (esc("[14~"), "press F4"),
            (esc("[26~"), "press F14"),
            (esc("[28~"), "press F15"),
            (esc("[29~"), "press F16"),
            (esc("[31~"), "press F17"),
            (esc("[34;5~"), "press F20+ctrl"),
            (esc("[3;1:3~"), "release delete"),
        ]
    )
    func legacyCSIKeys(input: String, expected: String) {
        #expect(parse(input) == expected)
    }

    @Test(
        "malformed legacy CSI keys are dropped",
        arguments: [
            esc("[2A"),  // a count, not key number 1
            esc("[1:1A"),  // a sub-field in the key number
            esc("[1;5;1A"),  // three fields
            esc("[1;5:1:1A"),  // three sub-fields in the modifiers
            esc("[1;0A"),  // modifiers 0
            esc("[1;257A"),  // modifiers past 256
            esc("[1;5:0A"),  // event type 0
            esc("[1;5:A"),  // empty event type
            esc("[1;+5A"),  // not a number
            esc("[R"),  // CSI R is a cursor report, not F3
            esc("[E"),  // not a key
            esc("[1;2Z"),  // CSI Z takes no parameters
            esc("[~"),  // no key number
            esc("[+3~"),  // a key number that isn't a number
            esc("[1000000003~"),  // ten digits
            esc("[16~"), esc("[22~"), esc("[27~"), esc("[30~"), esc("[35~"),  // gaps
            esc("[0~"),
        ]
    )
    func legacyCSIDropped(input: String) {
        #expect(parse(input) == "-")
    }

    @Test(
        "SS3 keys are taps",
        arguments: [
            (esc("OB"), "tap down"),
            (esc("OC"), "tap right"),
            (esc("OD"), "tap left"),
            (esc("OH"), "tap home"),
            (esc("OF"), "tap end"),
            (esc("OZ"), "-"),
            (esc("Ox"), "-"),
        ]
    )
    func ss3Keys(input: String, expected: String) {
        #expect(parse(input) == expected)
    }
}

// Kitty's CSI u: key codes, modifier and event fields, and text.
@Suite("Terminal input Kitty keys", .timeLimit(.minutes(1)))
struct TerminalInputKittyKeyTests {
    @Test(
        "Kitty key codes name their keys",
        arguments: [
            (9, "tab"), (13, "enter"), (27, "escape"), (127, "backspace"),
            (32, "space"), (65, "A"), (233, "é"), (55_295, "\u{D7FF}"),
            (57_399, "0"), (57_408, "9"), (57_409, "."), (57_410, "/"), (57_411, "*"),
            (57_412, "-"), (57_413, "+"), (57_414, "enter"), (57_415, "="), (57_416, ","),
            (57_417, "left"), (57_418, "right"), (57_419, "up"), (57_420, "down"),
            (57_421, "pageUp"), (57_422, "pageDown"), (57_423, "home"), (57_424, "end"),
            (57_425, "insert"), (57_426, "delete"),
            (57_441, "mod:shift"), (57_442, "mod:ctrl"), (57_443, "mod:alt"),
            (57_444, "mod:super"), (57_445, "mod:hyper"), (57_446, "mod:meta"),
            (57_447, "mod:shift"), (57_448, "mod:ctrl"), (57_449, "mod:alt"),
            (57_450, "mod:super"), (57_451, "mod:hyper"), (57_452, "mod:meta"),
            (57_344, "unmapped:57344"), (57_375, "unmapped:57375"),
            (57_427, "unmapped:57427"), (57_453, "unmapped:57453"),
            (63_743, "unmapped:63743"), (983_040, "unmapped:983040"),
            (1_048_573, "unmapped:1048573"), (1_048_576, "unmapped:1048576"),
            (1_114_109, "unmapped:1114109"),
            // Past Kitty's private-use keys, and between the private-use
            // planes, a code is its character.
            (63_744, "\u{F900}"), (65_281, "！"), (128_512, "😀"), (983_039, "\u{EFFFF}"),
            (1_048_574, "\u{FFFFE}"), (1_048_575, "\u{FFFFF}"), (1_114_110, "\u{10FFFE}"),
            (1_114_111, "\u{10FFFF}"),
        ]
    )
    func kittyKeyCodes(code: Int, name: String) {
        #expect(parse(esc("[\(code)u")) == "press \(name)")
    }

    @Test(
        "Kitty key codes that are controls or not scalars are dropped",
        arguments: [0, 8, 31, 128, 133, 159, 55_296, 56_319, 57_343, 1_114_112]
    )
    func kittyCodesDropped(code: Int) {
        #expect(parse(esc("[\(code)u")) == "-")
    }

    @Test(
        "Kitty fields: at most 3; code takes 3 sub-fields, modifiers 2, text any number",
        arguments: [
            (esc("[97::99u"), "press a"),  // empty shifted key, base key 99
            (esc("[97:65:97;2u"), "press a+shift"),
            (esc("[97;:3u"), "release a"),  // empty modifiers are 1
            (esc("[97;;97:98:99u"), #"press a "abc""#),
            (esc("[97;;9?u"), "press a"),  // text that isn't a number is empty
            (esc("[97;;u"), "press a"),
            (esc("[97:65:97:98u"), "-"),  // four sub-fields in the code field
            (esc("[97;;97:98:99:100u"), #"press a "abcd""#),
            (esc("[97;1:1:1u"), "-"),  // modifiers take at most an event type
            (esc("[97:?u"), "-"),  // an alternate key that isn't a number
            (esc("[97;1:u"), "-"),  // empty event type
            (esc("[;5u"), "-"),  // no key code
            (esc("[u"), "-"),
            (esc("[97;5;97;u"), "-"),
        ]
    )
    func kittyFieldRules(input: String, expected: String) {
        #expect(parse(input) == expected)
    }

    // The family emoji is five code points: man, ZWJ, woman, ZWJ, girl.
    @Test("Kitty text keeps a cluster of many code points")
    func kittyTextCluster() {
        var parser = TerminalInputParser()
        let family = "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}"
        let report = "\u{1B}[97;;128104:8205:128105:8205:128103u"

        let inputs = parser.feed(Data(report.utf8))

        #expect(
            inputs == [
                .key(KeyPress(key: .character("a"), modifiers: [], action: .press, text: family))
            ])
    }

    // "97;;" and 84 code points joined by ":" are 255 bytes.
    @Test("Kitty text of any length decodes within the sequence limit")
    func kittyTextAtLimit() {
        let typed = String(repeating: "a", count: 84)
        #expect(parse(kittyA(typing: 84)) == "press a \(String(reflecting: typed))")
    }

    // 85 code points make 258 bytes, past the 256-byte limit.
    @Test("Kitty text past the sequence limit drops the key")
    func kittyTextOverLimit() {
        #expect(parse(kittyA(typing: 85)) == "-")
    }
}

/// A Kitty press of `a` whose text is `count` copies of `a`.
private func kittyA(typing count: Int) -> String {
    esc("[97;;" + Array(repeating: "97", count: count).joined(separator: ":") + "u")
}
