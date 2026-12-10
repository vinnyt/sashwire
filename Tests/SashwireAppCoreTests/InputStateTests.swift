import SashwireCore
import Testing

@testable import SashwireAppCore

// Wire events planned as the CGEvents to post: keys, typed text, blocked
// shortcuts, releasing everything and how sure each event must be that the
// window is focused. Mouse events are in InputStateTests+Mouse.swift.
@Suite("Input state: keys")
struct InputStateTests {
    typealias Fixtures = AppCoreFixtures

    let start = ContinuousClock.now
    let geometry = Fixtures.inputGeometry

    @Test("a key goes down with its text and comes up with none")
    func keyDownThenUp() {
        var state = InputState()

        let down = state.plan(Fixtures.keyDown(0, "a"), geometry: geometry, now: start)
        let up = state.plan(Fixtures.keyUp(0), geometry: geometry, now: start)

        #expect(down == [Fixtures.postedKey(.down, 0, "a")])
        #expect(up == [Fixtures.postedKey(.up, 0)])
    }

    @Test("a second down of a held key is an autorepeat")
    func heldKeyRepeats() {
        var state = InputState()
        _ = state.plan(Fixtures.keyDown(0, "a"), geometry: geometry, now: start)

        let again = state.plan(Fixtures.keyDown(0, "a"), geometry: geometry, now: start)

        #expect(again == [Fixtures.postedKey(.autorepeat, 0, "a")])
    }

    @Test("an up of a key that isn't down is dropped")
    func upWithoutDownDropped() {
        var state = InputState()

        #expect(state.plan(Fixtures.keyUp(0), geometry: geometry, now: start).isEmpty)
    }

    @Test("a key with only text is typed at once, without Command or Control")
    func textOnlyKeyTapped() {
        var state = InputState()

        let down = state.plan(
            Fixtures.keyDown(nil, "é", [.command, .shift]), geometry: geometry, now: start)
        let up = state.plan(
            Fixtures.keyUp(nil, [.command, .shift]), geometry: geometry, now: start)

        #expect(
            down == [
                Fixtures.postedKey(.down, InputState.textKeyCode, "é", [.shift]),
                Fixtures.postedKey(.up, InputState.textKeyCode, "", [.shift]),
            ])
        #expect(up.isEmpty)
    }

    // Text on a Cmd or Ctrl key could be typed by an app that reads it
    // instead of the key code, as a text-only key never is.
    @Test(
        "a key with Command or Control held types no text, nor does its repeat",
        arguments: [Modifiers.command, .control, [.command, .shift], [.control, .option]]
    )
    func shortcutKeyTypesNoText(modifiers: Modifiers) {
        var state = InputState()

        let down = state.plan(Fixtures.keyDown(8, "c", modifiers), geometry: geometry, now: start)
        let again = state.plan(Fixtures.keyDown(8, "c", modifiers), geometry: geometry, now: start)

        #expect(down == [Fixtures.postedKey(.down, 8, "", modifiers)])
        #expect(again == [Fixtures.postedKey(.autorepeat, 8, "", modifiers)])
    }

    @Test(
        "a key with only Shift or Option held keeps its text",
        arguments: [Modifiers.shift, .option])
    func modifiedKeyKeepsText(modifiers: Modifiers) {
        var state = InputState()

        let down = state.plan(Fixtures.keyDown(8, "C", modifiers), geometry: geometry, now: start)

        #expect(down == [Fixtures.postedKey(.down, 8, "C", modifiers)])
    }

    @Test("a key with neither a key code nor text is dropped")
    func emptyKeyDropped() {
        var state = InputState()

        #expect(state.plan(Fixtures.keyDown(nil, ""), geometry: geometry, now: start).isEmpty)
    }

    @Test(
        "text is cut to whole characters within CGEvent's limit",
        arguments: [
            (String(repeating: "a", count: 30), String(repeating: "a", count: 20)),
            (String(repeating: "😀", count: 11), String(repeating: "😀", count: 10)),
        ]
    )
    func longTextCut(text: String, posted: String) {
        var state = InputState()

        let planned = state.plan(Fixtures.keyDown(0, text), geometry: geometry, now: start)

        #expect(planned == [Fixtures.postedKey(.down, 0, posted)])
    }

    @Test("control characters are removed from typed text")
    func controlTextStripped() {
        var state = InputState()

        let planned = state.plan(Fixtures.keyDown(0, "a\u{1B}b"), geometry: geometry, now: start)

        #expect(planned == [Fixtures.postedKey(.down, 0, "ab")])
    }

    @Test(
        "shortcuts that lock the Mac, log out or open Force Quit are never posted",
        arguments: [
            (0x0C, [.control, .command]), (0x0C, [.shift, .command]),
            (0x0C, [.option, .shift, .command]), (0x35, [.option, .command]),
        ] as [(UInt16, Modifiers)]
    )
    func blockedShortcuts(keyCode: UInt16, modifiers: Modifiers) {
        var state = InputState()

        let down = state.plan(
            Fixtures.keyDown(keyCode, "", modifiers), geometry: geometry, now: start)
        let up = state.plan(Fixtures.keyUp(keyCode, modifiers), geometry: geometry, now: start)

        #expect(down.isEmpty)
        #expect(up.isEmpty)
    }

    @Test("a blocked shortcut is dropped even as a repeat of a held key")
    func blockedRepeatDropped() {
        var state = InputState()
        _ = state.plan(Fixtures.keyDown(0x0C, "q", [.command]), geometry: geometry, now: start)

        let repeated = state.plan(
            Fixtures.keyDown(0x0C, "q", [.control, .command]), geometry: geometry, now: start)

        #expect(repeated.isEmpty)
    }

    @Test("after a blocked repeat, the held key's up is still posted")
    func blockedRepeatStillReleases() {
        var state = InputState()
        _ = state.plan(Fixtures.keyDown(0x0C, "q", [.command]), geometry: geometry, now: start)
        _ = state.plan(
            Fixtures.keyDown(0x0C, "q", [.control, .command]), geometry: geometry, now: start)

        var heldState = state
        let released = heldState.releaseAll()
        let up = state.plan(
            Fixtures.keyUp(0x0C, [.control, .command]), geometry: geometry, now: start)

        #expect(released == [Fixtures.postedKey(.up, 0x0C)])
        #expect(up == [Fixtures.postedKey(.up, 0x0C, "", [.control, .command])])
    }

    @Test(
        "modifier keys' own codes post nothing and leave nothing held",
        arguments: [0x36, 0x37, 0x38, 0x3A, 0x3B, 0x3F] as [UInt16]
    )
    func modifierKeyCodesDropped(keyCode: UInt16) {
        var state = InputState()

        let down = state.plan(Fixtures.keyDown(keyCode, ""), geometry: geometry, now: start)
        let up = state.plan(Fixtures.keyUp(keyCode), geometry: geometry, now: start)

        #expect(down.isEmpty)
        #expect(up.isEmpty)
        #expect(state.releaseAll().isEmpty)
    }

    @Test(
        "the codes just outside the modifier keys still post",
        arguments: [0x35, 0x40] as [UInt16]
    )
    func besideModifierCodesPosted(keyCode: UInt16) {
        var state = InputState()

        let down = state.plan(Fixtures.keyDown(keyCode, ""), geometry: geometry, now: start)

        #expect(down == [Fixtures.postedKey(.down, keyCode)])
    }

    @Test("Command-Q is posted, without its text")
    func commandQAllowed() {
        var state = InputState()

        let down = state.plan(
            Fixtures.keyDown(0x0C, "q", [.command]), geometry: geometry, now: start)

        #expect(down == [Fixtures.postedKey(.down, 0x0C, "", [.command])])
    }

    @Test("releasing everything lets go of held buttons, then held keys in press order")
    func releaseAllUpsEverything() {
        var state = InputState()
        _ = state.plan(Fixtures.keyDown(0, "a"), geometry: geometry, now: start)
        _ = state.plan(Fixtures.keyDown(8, "c"), geometry: geometry, now: start)
        _ = state.plan(Fixtures.mouse(.down, .left), geometry: geometry, now: start)

        let released = state.releaseAll()
        let again = state.releaseAll()

        #expect(
            released == [
                Fixtures.postedMouse(.up, .left, clickCount: 1),
                Fixtures.postedKey(.up, 0), Fixtures.postedKey(.up, 8),
            ])
        #expect(again.isEmpty)
    }

    @Test(
        "presses wait for focus, repeats check it once, the rest follow their press",
        arguments: [
            (Fixtures.keyDown(8, "c"), FocusCheck.untilFocused),
            (Fixtures.keyDown(0, "a"), .once),
            (Fixtures.keyDown(nil, "é"), .untilFocused), (Fixtures.keyUp(0), .notNeeded),
            (Fixtures.mouse(.down, .left), .untilFocused),
            (Fixtures.mouse(.scroll, .noButton, scrollY: 1), .untilFocused),
            (Fixtures.mouse(.drag, .left), .notNeeded), (Fixtures.mouse(.up, .left), .notNeeded),
            (Fixtures.mouse(.move, .noButton), .notNeeded),
        ]
    )
    func focusCheck(event: InputEvent, check: FocusCheck) {
        var state = InputState()
        _ = state.plan(Fixtures.keyDown(0, "a"), geometry: geometry, now: start)

        #expect(state.focusCheck(for: event) == check)
    }
}
