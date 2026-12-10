import SashwireCore
import Testing

@testable import SashwireCLI

// Kitty mode unless a test says otherwise. Strings are what Ghostty sends;
// a comment names the fixture row (file and label) when one has it.
@Suite("Input forwarder", .timeLimit(.minutes(1)))
struct InputForwarderTests {
    private typealias Rig = ForwarderRig

    @Test("a Kitty press is sent down and its release up")
    func pressThenRelease() {
        // ghostty-1.4.0-macos-kitty.tsv "a with its text", then "a up".
        let actions = Rig.forwarded("\u{1B}[97;;97u\u{1B}[97;1:3u")

        #expect(actions == [Rig.down(0, "a"), Rig.up(0)])
    }

    @Test("a release of a key never sent down is dropped")
    func releaseWithoutPressDropped() {
        // ghostty-1.4.0-macos-kitty.tsv "a up".
        #expect(Rig.forwarded("\u{1B}[97;1:3u") == [])
    }

    @Test("a legacy press is sent down and up at once")
    func legacyPressIsTapped() {
        // ghostty-1.4.0-macos-legacy.tsv "up": press up.
        #expect(Rig.forwarded("\u{1B}[A", .legacy) == [Rig.down(0x7E), Rig.up(0x7E)])
    }

    @Test("a legacy Ctrl-C byte is sent as Ctrl-C, down and up")
    func rawCtrlCIsTapped() {
        // ghostty-1.4.0-macos-legacy.tsv "ctrl+c".
        let actions = Rig.forwarded("\u{3}", .legacy)

        #expect(actions == [Rig.down(8, "", [.control]), Rig.up(8, [.control])])
    }

    @Test("a repeat is another down")
    func repeatSendsDown() {
        let actions = Rig.forwarded("\u{1B}[97;;97u\u{1B}[97;1:2u")

        #expect(actions == [Rig.down(0, "a"), Rig.down(0)])
    }

    @Test(
        "a key the prefix took doesn't type as it repeats",
        arguments: [
            // Prefix, then o (reserved) held until it repeats.
            ("\u{1B}[111;;111u\u{1B}[111;1:2;111u\u{1B}[111;1:3u", []),
            // Prefix, then a (Cmd-A) held until it repeats.
            (
                "\u{1B}[97;;97u\u{1B}[97;1:2;97u\u{1B}[97;1:3u",
                [ForwarderRig.down(0, "", [.command]), ForwarderRig.up(0, [.command])]
            ),
            // The prefix twice, the second held until it repeats.
            (
                "\u{1B}[93;5u\u{1B}[93;5:2u\u{1B}[93;5:3u",
                [ForwarderRig.down(0x1E, "", [.control]), ForwarderRig.up(0x1E, [.control])]
            ),
        ] as [(String, [ForwardAction])]
    )
    func repeatOfTakenKeyDropped(bytes: String, sent: [ForwardAction]) {
        #expect(Rig.forwarded("\u{1B}[93;5u\u{1B}[93;5:3u" + bytes) == sent)
    }

    @Test("modifier keys alone send nothing")
    func modifierKeysNotSent() {
        // ghostty-1.4.0-macos-kitty.tsv "left shift down", then "left shift up".
        #expect(Rig.forwarded("\u{1B}[57441;2u\u{1B}[57441;1:3u") == [])
    }

    @Test("Cmd-C goes down with Command and up as released")
    func cmdCForwarded() {
        // ghostty-1.4.0-macos-kitty.tsv "cmd+c, cmd let go first".
        let actions = Rig.forwarded(
            "\u{1B}[57444;9u\u{1B}[99;9u\u{1B}[57444;1:3u\u{1B}[99;1:3u")

        #expect(actions == [Rig.down(8, "", [.command]), Rig.up(8)])
    }

    @Test("prefix q quits and sends nothing")
    func prefixQuits() {
        // ghostty-1.4.0-macos-kitty.tsv "prefix ctrl+], then tab, q and space",
        // up to q's press.
        let actions = Rig.forwarded(
            "\u{1B}[93;5u\u{1B}[93;5:3u\u{1B}[57442;1:3u\u{1B}[113;;113u")

        #expect(actions == [.quit])
    }

    @Test("Caps Lock pressed after the prefix keeps it armed, so q still quits")
    func prefixThenCapsLockQuits() {
        // kitty-keyboard-spec.tsv "caps lock key is unmapped", then its release
        // and q, with Caps Lock now on.
        let actions = Rig.forwarded(
            "\u{1B}[93;5u\u{1B}[93;5:3u\u{1B}[57358u\u{1B}[57358;65:3u\u{1B}[113;65;81u")

        #expect(actions == [.quit])
    }

    @Test("after the prefix Tab is Cmd-Tab, its own release is dropped, and keys go on")
    func prefixThenTabFromCapture() {
        // ghostty-1.4.0-macos-kitty.tsv "prefix ctrl+], then tab, q and space".
        let actions = Rig.forwarded(
            "\u{1B}[93;5u\u{1B}[93;5:3u\u{1B}[57442;1:3u\u{1B}[9u\u{1B}[9;1:3u"
                + "\u{1B}[113;;113u\u{1B}[32;;32u\u{1B}[113;1:3u\u{1B}[32;1:3u")

        #expect(
            actions == [
                Rig.down(0x30, "", [.command]), Rig.up(0x30, [.command]),
                Rig.down(0x0C, "q"), Rig.down(0x31, " "), Rig.up(0x0C), Rig.up(0x31),
            ])
    }

    @Test("after the prefix a key goes down and up with Command, without its text")
    func prefixCommandKey() {
        let actions = Rig.forwarded("\u{1B}[93;5u\u{1B}[93;5:3u\u{1B}[97;;97u\u{1B}[97;1:3u")

        #expect(actions == [Rig.down(0, "", [.command]), Rig.up(0, [.command])])
    }

    @Test("the prefix twice sends Ctrl-] down and up")
    func prefixPrefixSendsCtrlBracket() {
        // ghostty-1.4.0-macos-legacy.tsv "ctrl+]", twice.
        let actions = Rig.forwarded("\u{1D}\u{1D}", .legacy)

        #expect(actions == [Rig.down(0x1E, "", [.control]), Rig.up(0x1E, [.control])])
    }

    @Test("prefix w opens the windows and prefix ? the help, and neither is sent")
    func prefixWindowsAndHelp() {
        // The prefix, w down and up; the prefix, Shift-/ down and up.
        let actions = Rig.forwarded(
            "\u{1B}[93;5u\u{1B}[93;5:3u\u{1B}[119;;119u\u{1B}[119;1:3u"
                + "\u{1B}[93;5u\u{1B}[93;5:3u\u{1B}[47;2;63u\u{1B}[47;2:3u")

        #expect(actions == [.windows, .help])
    }

    @Test("the prefix reads keys in the forwarder's protocol: legacy W is w, Kitty Shift-W isn't")
    func prefixReadsKeyboard() {
        // ghostty-1.4.0-macos-legacy.tsv "ctrl+]", then "shift+a" with W; then
        // "ctrl+]" and ?.
        #expect(Rig.forwarded("\u{1D}W\u{1D}?", .legacy) == [.windows, .help])
        #expect(
            Rig.forwarded("\u{1B}[93;5u\u{1B}[93;5:3u\u{1B}[119;2;87u")
                == [Rig.down(0x0D, "", [.shift, .command]), Rig.up(0x0D, [.shift, .command])])
    }

    @Test(
        "in Kitty mode Ghostty's keybind bytes are the keys pressed",
        arguments: [
            // ghostty-1.4.0-macos-kitty.tsv "cmd+left through Ghostty's keybind,
            // then left up": tap a+ctrl.
            ("\u{1}", (UInt16(0x7B), Modifiers.command)),
            ("\u{5}", (0x7C, .command)),
            // ghostty-1.4.0-macos-kitty.tsv "option+left through Ghostty's
            // keybind": tap b+alt.
            ("\u{1B}b", (0x7B, .option)),
            ("\u{1B}f", (0x7C, .option)),
        ] as [(String, (UInt16, Modifiers))]
    )
    func ghosttyKeybindsMapped(bytes: String, key: (code: UInt16, modifiers: Modifiers)) {
        let actions = Rig.forwarded(bytes)

        #expect(
            actions == [Rig.down(key.code, "", key.modifiers), Rig.up(key.code, key.modifiers)])
    }

    @Test("in legacy mode the keybind bytes stay control keys")
    func keybindBytesStayInLegacy() {
        // ghostty-1.4.0-macos-legacy.tsv "ctrl+a".
        let actions = Rig.forwarded("\u{1}", .legacy)

        #expect(actions == [Rig.down(0x00, "", [.control]), Rig.up(0x00, [.control])])
    }

    @Test(
        "in Kitty mode what a stall leaves behind is never typed",
        arguments: [
            [.bytes("\u{1B}"), .stall],
            [.bytes("\u{1B}["), .stall],
            // A mouse report split by a stall: its tail is taps 0 and M.
            [.bytes("\u{1B}[<0;400;25"), .stall, .bytes("0M")],
            // A key split by a stall: its tail is taps 7 and u.
            [.bytes("\u{1B}[97;;9"), .stall, .bytes("7u")],
        ] as [[TerminalPiece]]
    )
    func kittyStalledTailDropped(pieces: [TerminalPiece]) {
        #expect(Rig.forwarded(pieces) == [])
    }

    @Test("in Kitty mode a stalled tail is dropped before the prefix sees it")
    func stalledTailKeepsPrefix() {
        // The prefix, then a mouse report split by a stall (taps 0 and M), then
        // q: the taps neither disarm the prefix nor are typed.
        let actions = Rig.forwarded([
            .bytes("\u{1B}[93;5u"), .bytes("\u{1B}[<0;400;25"), .stall, .bytes("0M"),
            .bytes("\u{1B}[113;;113u"),
        ])

        #expect(actions == [.quit])
    }

    @Test("in Kitty mode a stalled paste's plain rest is dropped")
    func kittyStalledPasteRestDropped() {
        let actions = Rig.forwarded([
            .bytes("\u{1B}[200~ab"), .stall, .bytes("c\u{1B}[201~"),
        ])

        #expect(actions == [Rig.down(0x00, "a"), Rig.up(0x00), Rig.down(0x0B, "b"), Rig.up(0x0B)])
    }

    @Test("in legacy mode a lone ESC is Escape once its time runs out")
    func legacyEscapeAfterStall() {
        // ghostty-1.4.0-macos-legacy.tsv "escape alone, then the timeout".
        let actions = Rig.forwarded([.bytes("\u{1B}"), .stall], .legacy)

        #expect(actions == [Rig.down(0x35), Rig.up(0x35)])
    }

    // An input method, dictation or the emoji picker commits its text as
    // UTF-8 bytes, not key events; none of it has a key code.
    @Test(
        "in Kitty mode non-ASCII text typed as bytes goes as text, a key a character",
        arguments: ["é", "日本", "👍"])
    func kittyTextTyped(text: String) {
        #expect(Rig.forwarded(text) == text.map { Rig.down(nil, String($0)) })
    }

    @Test(
        "in Kitty mode an ASCII tap and a tap with Alt are still dropped",
        arguments: ["a", "\u{1B}a", "\u{1B}é"])
    func kittyOtherTapsDropped(bytes: String) {
        #expect(Rig.forwarded(bytes) == [])
    }

    @Test("in Kitty mode a raw Ctrl-] byte is dropped, so it can't arm the prefix")
    func kittyRawPrefixDropped() {
        #expect(Rig.forwarded("\u{1D}q") == [])
    }

    @Test("focus lost releases held buttons at their last position, then held keys")
    func focusLostReleasesEverything() throws {
        var rig = Rig(pointer: try Rig.geometry())
        _ = rig.type("\u{1B}[97;;97u\u{1B}[<0;400;250M")

        // ghostty-1.4.0-macos-kitty.tsv "focus out".
        #expect(rig.type("\u{1B}[O") == [Rig.mouse(.up, .left, at: Rig.centre), Rig.up(0)])
        #expect(rig.type("\u{1B}[97;1:3u\u{1B}[<0;400;250m") == [])
    }

    @Test("focus lost disarms the prefix")
    func focusLostDisarmsPrefix() {
        let actions = Rig.forwarded("\u{1B}[93;5u\u{1B}[O\u{1B}[113;;113u")

        #expect(actions == [Rig.down(0x0C, "q")])
    }

    @Test("a key typed as text sends no up, and its release still clears it")
    func textKeyUpClearsHeld() {
        var rig = Rig()

        #expect(rig.type("\u{1B}[233;;233u") == [Rig.down(nil, "é")])
        #expect(rig.type("\u{1B}[233;1:3u") == [])
        #expect(rig.type("\u{1B}[233;;233u\u{1B}[O") == [Rig.down(nil, "é")])
    }

    @Test(
        "focus gained and the terminal's replies send nothing",
        arguments: [
            TerminalInput.focus(.gained),
            .graphicsReply(imageID: 31, message: "OK"),
            .deviceAttributes,
            .cellSize(width: 10, height: 20),
            .keyboardFlags(31),
            .modeReport(mode: 1016, setting: .set),
        ]
    )
    func repliesSendNothing(input: TerminalInput) {
        var rig = Rig()

        #expect(rig.forward([input]) == [])
    }
}
