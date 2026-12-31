import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias Loop = ShowFlowLoopTests

// Focus moved by keys, with splits on, in a Kitty terminal split right
// (`PaneRig`): pane 1 on the left, focused, shows window 42, and pane 2
// on the right shows window 7, each with frame 1 drawn, unless a test
// says otherwise. Driven a step at a time.
@Suite("Pane focus", .timeLimit(.minutes(1)))
struct PaneFocusTests {
    // What pane 2 shows when focus moves there and nothing is raised.
    enum Unraised: CaseIterable {
        // Its picker.
        case picker

        // Window 7, which closed: it waits for the app's new window.
        case waiting
    }

    private static let one = ShowPane.firstID
    private static let two = PaneID(2)

    // Kitty keys. The prefix, as ghostty-1.4.0-macos-kitty.tsv "prefix
    // ctrl+], then tab, q and space" reports Ctrl-] going down; then o,
    // as "a with its text" reports a; then Right, as "left down, up"
    // reports Left.
    private static let prefix = "\u{1B}[93;5u"
    private static let nextPane = prefix + "\u{1B}[111;;111u"
    private static let rightPane = prefix + "\u{1B}[1;1:1C"

    // a going down, its release; a, b and c each down then up; q too.
    private static let aDown = "\u{1B}[97;;97u"
    private static let aUp = "\u{1B}[97;1:3u"
    private static let abc =
        aDown + aUp + "\u{1B}[98;;98u\u{1B}[98;1:3u\u{1B}[99;;99u\u{1B}[99;1:3u"
    private static let typedQ = "\u{1B}[113;;113u\u{1B}[113;1:3u"

    // x going down: typed in a picker's filter.
    private static let x = "\u{1B}[120;;120u"

    // Ctrl-C and Esc going down: PickerSwitchTests' Kitty keys.
    private static let interrupts = [
        (PickerSwitchTests.FirstFrame.kittyInterrupt, key(0x08, "", .control, phase: .down)),
        (PickerSwitchTests.kittyEscape, key(0x35, "", phase: .down)),
    ]

    private static let raise7 = Message.raise(windowID: 7)

    // Review Focus 1.
    @Test("keys typed after prefix o in the same read reach the new pane's window")
    func keysAfterNextPane() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = await Self.twoPanes(start)

        try await flow.read(Data((Self.nextPane + Self.aDown + Self.aUp).utf8), &state)

        let sent = await LaunchListFlowTests.sent(fake, state)
        #expect(sent == [Self.raise7] + Self.stroke(0x00, "a", for: 7))
        #expect(state.layout.focused == Self.two)
    }

    // Review Focus 1, from a picker. The page isn't timed against the
    // raise: the terminal and the link share no order. Then the focus
    // change draws the two title rows again: pane 1's page, dimmed, and
    // pane 2's title row with ●, all it draws in pane 2's cells.
    @Test("keys after prefix o in a picker reach the new pane's window, and the picker draws first")
    func keysAfterNextPaneInPicker() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(over: fake, in: terminal)
        var state = await PaneRig.showing(
            PaneRig.notes, in: Self.two, Self.split(start), frame: Loop.frame(1, windowID: 7))

        try await flow.read(Data((Self.x + Self.nextPane + Self.abc).utf8), &state)

        let size = PickerRig.fullTerminal
        let left = try #require(state.layout.frames(in: size).first { $0.id == Self.one })
        let canvas = PaneCanvas(left, in: size)
        var picker = try #require(state.panes.pane(Self.one)).picker
        let page = picker.page(terminalRows: canvas.rows)
        let typed = PaneTitle.pickerScreen(page, on: canvas, mark: .focused)
        let dimmed = PaneTitle.pickerScreen(page, on: canvas, mark: .unfocused)
        let shown = try #require(state.panes.pane(Self.two)?.shown)
        let title = shown.titleRow(on: PaneCanvas(PaneFixtures.right, in: size), mark: .focused)
        #expect(picker.list.query == "x")
        #expect(terminal.written == [typed, dimmed, title].map { Data($0.utf8) })
        #expect(DrawnCells(typed + dimmed, in: size).lie(in: PaneRepliesTests.left))
        #expect(DrawnCells(title, in: size).lie(in: PaneFixtures.right.title))
        let sent = await LaunchListFlowTests.sent(fake, state)
        #expect(sent == [Self.raise7] + Self.abcSent(to: 7))
        #expect(state.layout.focused == Self.two)
    }

    // Review Focus 1, while a window waits for its follow.
    @Test("keys after prefix o while waiting for the app's new window reach the new pane")
    func keysAfterNextPaneWhileWaiting() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = await Self.twoPanes(start)
        try await Self.close(Self.one, flow, &state)
        let before = await LaunchListFlowTests.sent(fake, state).count

        try await flow.read(Data((Self.nextPane + Self.abc).utf8), &state)

        let sent = Array(await LaunchListFlowTests.sent(fake, state).dropFirst(before))
        #expect(sent == [Self.raise7] + Self.abcSent(to: 7))
        #expect(state.layout.focused == Self.two)
        #expect(state.panes.pane(Self.one)?.shown?.waitsForFollow == true)
        PaneTicksTests.stopTicks(flow, &state)
    }

    // Review Focus 1, before the first frame of a picked window.
    @Test(
        "Ctrl-C after prefix o before a picked window's first frame reaches the new pane",
        arguments: interrupts)
    func interruptAfterNextPane(key: String, down: KeyEvent) async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = await PaneRig.showing(
            ShowRig.window, in: Self.one, Self.split(start), frame: nil)
        state = await PaneRig.showing(
            PaneRig.notes, in: Self.two, state, frame: Loop.frame(1, windowID: 7))

        // Throws on a quit.
        try await flow.read(Data((Self.nextPane + key).utf8), &state)

        let sent = await LaunchListFlowTests.sent(fake, state)
        #expect(sent == [Self.raise7, .input(.key(down))])
        #expect(state.panes.pane(Self.one)?.shown?.window == ShowRig.window)
        #expect(state.panes.pane(Self.two)?.shown?.window == PaneRig.notes)
        #expect(state.layout.focused == Self.two)
    }

    // Pane 1 is the leftmost, so Left moves nothing; prefix q after it
    // then quits, as with splits off, rather than Esc cancelling the show.
    @Test("before a picked window's first frame, keys after a pane key that moves nothing stay")
    func keysAfterUnmovedFocus() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = await PaneRig.showing(
            ShowRig.window, in: Self.one, Self.split(start), frame: nil)
        state = await PaneRig.showing(
            PaneRig.notes, in: Self.two, state, frame: Loop.frame(1, windowID: 7))
        let keys = Self.prefix + "\u{1B}[1;1:1D" + Self.prefix + "\u{1B}[113;;113u"

        await #expect(throws: ShowEnd.quit) {
            try await flow.read(Data((keys + PickerSwitchTests.kittyEscape).utf8), &state)
        }

        #expect(await LaunchListFlowTests.sent(fake, state).isEmpty)
        #expect(state.layout.focused == Self.one)
    }

    // Review Focus 3.
    @Test("leaving a pane sends its held key and button ups before the raise")
    func leavingReleasesHeld() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = await Self.twoPanes(start)
        let (column, row) = try Self.pointing(in: Self.one, &state)
        // a going down, then the left button going down in 42's picture.
        let leftDown = "\u{1B}[<0;\(column);\(row)M"
        try await flow.read(Data((Self.aDown + leftDown).utf8), &state)
        let held = ShowRig.inputs(await LaunchListFlowTests.sent(fake, state))

        try await flow.read(Data(Self.nextPane.utf8), &state)

        guard held.count == 2, case .mouse(let press) = held[1] else {
            Issue.record("held \(held)")
            return
        }
        let buttonUp = MouseEvent(
            windowID: 42, x: press.x, y: press.y, button: .left, action: .up, scrollX: 0,
            scrollY: 0, modifiers: [])
        let ups: [Message] = [.input(.mouse(buttonUp)), .input(.key(Self.key(0x00, for: 42)))]
        let sent = await LaunchListFlowTests.sent(fake, state)
        #expect(Array(sent.dropFirst(2)) == ups + [Self.raise7])
    }

    // Review Focus 3.
    @Test("leaving a pane whose window waits for its follow sends no ups")
    func waitingSendsNoUps() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = await Self.twoPanes(start)
        try await flow.read(Data(Self.aDown.utf8), &state)
        try await Self.close(Self.one, flow, &state)
        let before = await LaunchListFlowTests.sent(fake, state)

        try await flow.read(Data(Self.nextPane.utf8), &state)

        let sent = Array(await LaunchListFlowTests.sent(fake, state).dropFirst(before.count))
        #expect(ShowRig.inputs(before) == [.key(Self.key(0x00, "a", for: 42, phase: .down))])
        #expect(sent == [Self.raise7])
        PaneTicksTests.stopTicks(flow, &state)
    }

    @Test("a prefix armed in one pane never acts in another")
    func prefixStaysInPane() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = await Self.twoPanes(start)
        try await flow.read(Data(Self.prefix.utf8), &state)

        // As a click will, in increment 4.
        let toTwo = state.layout.focus(Self.two)
        try await flow.changeFocus(from: Self.one, &state)
        try await flow.read(Data(Self.typedQ.utf8), &state)
        let toOne = state.layout.focus(Self.one)
        try await flow.changeFocus(from: Self.two, &state)
        // Throws on a quit.
        try await flow.read(Data(Self.typedQ.utf8), &state)

        let sent = await LaunchListFlowTests.sent(fake, state)
        #expect(toTwo && toOne)
        let raise42 = Message.raise(windowID: 42)
        let strokes = Self.stroke(0x0C, "q", for: 7) + [raise42] + Self.stroke(0x0C, "q", for: 42)
        #expect(sent == [Self.raise7] + strokes)
    }

    @Test("a prefix armed in one picker pane never acts in another")
    func prefixStaysInPicker() async throws {
        let (flow, start) = PickerRig.steps()
        var state = Self.split(start)
        try await flow.read(Data(Self.prefix.utf8), &state)

        let toTwo = state.layout.focus(Self.two)
        try await flow.changeFocus(from: Self.one, &state)
        // Throws on a quit.
        try await flow.read(Data(Self.typedQ.utf8), &state)

        #expect(toTwo)
        #expect(state.panes.pane(Self.two)?.picker.list.query == "q")
        #expect(state.panes.pane(Self.one)?.picker.list.query.isEmpty == true)
    }

    @Test("an arrow moves focus to the neighbour on that side; one with none changes nothing")
    func arrowMovesFocus() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = await Self.twoPanes(start)

        try await flow.read(Data(Self.rightPane.utf8), &state)
        let moved = state.layout.focused
        try await flow.read(Data(Self.rightPane.utf8), &state)

        #expect(moved == Self.two)
        #expect(state.layout.focused == Self.two)
        #expect(await LaunchListFlowTests.sent(fake, state) == [Self.raise7])
    }

    @Test(
        "focus moving to a picker pane sends no raise; to a window waiting for its follow neither",
        arguments: Unraised.allCases)
    func noRaise(_ unraised: Unraised) async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = await PaneRig.showing(
            ShowRig.window, in: Self.one, Self.split(start), frame: Loop.frame(1))
        if unraised == .waiting {
            state = await PaneRig.showing(
                PaneRig.notes, in: Self.two, state, frame: Loop.frame(1, windowID: 7))
            try await Self.close(Self.two, flow, &state)
        }
        let before = await LaunchListFlowTests.sent(fake, state).count

        try await flow.read(Data(Self.nextPane.utf8), &state)

        let sent = await LaunchListFlowTests.sent(fake, state)
        #expect(state.layout.focused == Self.two)
        #expect(sent.dropFirst(before).isEmpty)
        PaneTicksTests.stopTicks(flow, &state)
    }

    // Pin: 1.1 swallows o; this fails only to compile until SplitsSwitch
    // exists.
    @Test("with splits off, prefix o does nothing")
    func splitsOffIgnoresO() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(over: fake, in: terminal)
        var state = await Self.twoPanes(start, splits: .off)

        try await flow.read(Data(Self.nextPane.utf8), &state)

        #expect(state.layout.focused == Self.one)
        #expect(await LaunchListFlowTests.sent(fake, state).isEmpty)
        #expect(terminal.written.isEmpty)
    }
}

extension PaneFocusTests {
    // `start` split right (`PaneRig.split`), read in Kitty modes with
    // splits as `splits` says: both panes show their pickers.
    private static func split(_ start: ShowState, splits: SplitsSwitch = .on) -> ShowState {
        var state = PaneRig.split(start)
        state.modes = ShowRig.kitty
        state.splits = splits
        state.keys = PickerKeys(modes: ShowRig.kitty, splits: splits)
        return state
    }

    // `split(start, splits:)` with pane 1 showing 42 and pane 2 showing
    // 7, each with frame 1 drawn.
    private static func twoPanes(_ start: ShowState, splits: SplitsSwitch = .on) async
        -> ShowState
    {
        let state = await PaneRig.showing(
            ShowRig.window, in: one, split(start, splits: splits), frame: Loop.frame(1))
        return await PaneRig.showing(
            PaneRig.notes, in: two, state, frame: Loop.frame(1, windowID: 7))
    }

    // The app's noSuchWindow for pane `pane`'s window: it closed, and the
    // pane waits for the app's new one. The focused pane is current after.
    private static func close(_ pane: PaneID, _ flow: ShowFlow, _ state: inout ShowState)
        async throws
    {
        _ = state.panes.act(on: pane)
        let shown = try #require(state.shown)
        try await flow.waitForNewWindow(after: shown, &state)
        _ = state.panes.act(on: state.layout.focused)
    }

    // Maps the mouse over pane `pane`'s frame, as drawing it does, and
    // gives the terminal pixel at the middle of its picture.
    private static func pointing(in pane: PaneID, _ state: inout ShowState) throws
        -> (column: Int, row: Int)
    {
        _ = state.panes.act(on: pane)
        let placement = try #require(state.shown?.sent?.placement)
        let pointer = try #require(
            PointerGeometry(
                placement: placement, cell: state.cell, frameWidth: 16, frameHeight: 10,
                encoding: .pixels))
        state.shown?.pointer = pointer
        _ = state.panes.act(on: state.layout.focused)
        let column = (placement.column * 2 + placement.columns) * state.cell.width / 2
        let row = (placement.row * 2 + placement.rows) * state.cell.height / 2
        return (column, row)
    }

    // Key `keyCode` of window `windowID` going `phase`; ups carry no text.
    private static func key(
        _ keyCode: UInt16, _ text: String = "", _ modifiers: Modifiers = [],
        for windowID: UInt32 = 7,
        phase: KeyPhase = .up
    ) -> KeyEvent {
        KeyEvent(
            windowID: windowID, keyCode: keyCode, text: text, modifiers: modifiers, phase: phase)
    }

    // Key `keyCode` going down with `text`, then up, sent to `windowID`.
    private static func stroke(_ keyCode: UInt16, _ text: String, for windowID: UInt32)
        -> [Message]
    {
        [
            .input(.key(key(keyCode, text, for: windowID, phase: .down))),
            .input(.key(key(keyCode, for: windowID))),
        ]
    }

    // `abc` as sent to `windowID`.
    private static func abcSent(to windowID: UInt32) -> [Message] {
        stroke(0x00, "a", for: windowID) + stroke(0x0B, "b", for: windowID)
            + stroke(0x08, "c", for: windowID)
    }
}
