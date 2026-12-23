import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias Launch = LaunchListFlowTests
private typealias Loop = ShowFlowLoopTests
private typealias Split = PaneSplitTests

// Choosing a window another pane shows: the picker asks first, and only
// y, n, Esc and prefix q do anything (owner questions 5 and 6). With
// splits on, in legacy keys unless a test says, in `PickerRig.fullTerminal`
// split right (`PaneRig`): pane 1 on the left shows window 7, Notes'
// "Groceries", with frame 1 drawn whole; pane 2 on the right is focused,
// in its picker listing that window (`asking(_:_:)`). Driven a step at a
// time.
@Suite("Same window", .timeLimit(.minutes(1)))
struct SameWindowTests {
    static let one = ShowPane.firstID
    static let two = PaneID(2)

    // The fixtures' left pane, 39 columns wide, and right pane, 40
    // columns from column 40.
    static let left = PaneCanvas(PaneFixtures.left, in: PaneFixtures.terminal)
    static let right = PaneCanvas(PaneFixtures.right, in: PaneFixtures.terminal)

    // Where the right pane's title row starts.
    static let rightStart = TerminalControl.moveCursor(row: 0, column: 40)

    // Window 7 in the right pane, 40 columns by 23 rows.
    static let rightPane = PaneSize(windowID: 7, pixelWidth: 400, pixelHeight: 460)

    // Kitty keys: Enter going down; y going down, then up; y's release
    // alone.
    static let kittyEnter = "\u{1B}[13u"
    static let yDown = "\u{1B}[121;;121u"
    static let yUp = "\u{1B}[121;1:3u"

    @Test("choosing a window another pane shows asks, and sends nothing")
    func asks() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(over: fake, in: terminal)
        var state = try await Self.asking(flow, start)
        let before = terminal.written.count

        try await flow.read(Data("\r".utf8), &state)

        let writes = Array(terminal.written.dropFirst(before))
        let text = try #require(writes.last.flatMap { Self.titleText($0, at: Self.rightStart) })
        let question = SameWindowQuestion(window: PaneRig.notes, other: Self.one)
        #expect(state.panes.current.question == question)
        #expect(state.shown == nil)
        #expect(writes.count == 1)
        #expect(writes.last == Data(Self.questionPage(state).utf8))
        // 40 columns with ●: the header takes 38.
        #expect(text.hasPrefix("Notes is in"))
        #expect(text.hasSuffix(" Show here? [y/n] ●"))
        #expect(CellWidth.of(text) == 40)
        #expect(state.panes.pane(Self.one)?.shown?.window == PaneRig.notes)
        #expect(await Launch.sent(fake, state).isEmpty)
        PaneTicksTests.stopTicks(flow, &state)
    }

    @Test("y moves the window here: the app sees only a resize")
    func yesMoves() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(over: fake, in: terminal)
        var state = try await Self.asked(flow, start)
        let first = try #require(state.panes.pane(Self.one))
        let oneIDs = Set(first.images.ids(tiles: first.placedTiles))
        let before = terminal.written.count

        try await flow.read(Data("y".utf8), &state)
        await flow.output.idle()

        let writes = Array(terminal.written.dropFirst(before))
        let left = try #require(state.panes.pane(Self.one))
        let moved = try #require(state.panes.pane(Self.two)?.shown)
        var picker = left.picker
        let page = PaneTitle.pickerScreen(
            picker.page(terminalRows: Self.left.rows), on: Self.left, mark: .unfocused)
        let title = Self.right.clear + moved.titleRow(on: Self.right, mark: .focused)
        let live = Split.live(terminal, in: PickerRig.fullTerminal)
        #expect(
            await Launch.sent(fake, state) == [.listRequest(1), .resize(Self.rightPane)])
        #expect(left.shown == nil && left.picker.returnWindow == nil)
        #expect(state.schedule.need(of: Self.one) == WindowPicker.refreshInterval)
        #expect(moved.window == PaneRig.notes && moved.lastFrame == Loop.frame(1, windowID: 7))
        #expect(moved.pane == Self.rightPane)
        #expect(state.panes.current.question == nil && Split.agrees(state))
        #expect(writes.count == 4)
        let deleted = DrawnCells(writes[0], in: PickerRig.fullTerminal).deletedIDs
        #expect(deleted.sorted() == oneIDs.sorted())
        #expect(Array(writes[1...2]) == [Data(page.utf8), Data(title.utf8)])
        let rects = [Self.left.cells, Self.right.cells, Self.right.cells]
        #expect(Split.each(writes[1...], in: rects, PickerRig.fullTerminal))
        #expect(live.isDisjoint(with: oneIDs) && !live.isEmpty)
        #expect(try Split.placedLive(state, terminal))
        PaneTicksTests.stopTicks(flow, &state)
    }

    // Review Focus 2 (third case).
    @Test("after y, frames and errors for the window go to its new pane")
    func answersFollowTheMove() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = try await Self.asked(flow, start)
        try await flow.read(Data("y".utf8), &state)
        await flow.output.idle()
        let before = terminal.written.count
        let frame = Loop.frame(2, windowID: 7)

        await Self.handle(.frame(frame), flow, &state)

        let drawn = DrawnCells(
            terminal.written.dropFirst(before).reduce(Data(), +), in: PickerRig.fullTerminal)
        #expect(!drawn.cells.isEmpty && drawn.lie(in: Self.right.cells))
        #expect(state.panes.pane(Self.two)?.shown?.lastFrame == frame)
        #expect(state.panes.pane(Self.one)?.shown == nil)

        let failure = ErrorReply(code: .internal, message: "Capture stopped.", key: .window(7))
        try await flow.handleServerMessage(.error(failure), &state)

        let second = try #require(state.panes.pane(Self.two))
        let first = try #require(state.panes.pane(Self.one))
        #expect(second.shown == nil)
        #expect(second.picker.notice == PickerNotice(text: "Capture stopped."))
        #expect(first.shown == nil && first.picker.notice == nil)
        PaneTicksTests.stopTicks(flow, &state)
    }

    @Test("n or Esc leaves the picker as it was", arguments: ["n", "N", "\u{1B}"])
    func noLeaves(_ key: String) async throws {
        let fake = FakeLink([], then: .staysOpen)
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(over: fake, in: terminal)
        var state = try await Self.asked(flow, start)
        var asked = state.picker
        let page = asked.page(terminalRows: Self.right.rows)

        try await Self.type(key, flow, &state)

        var picker = state.picker
        let screen = PaneTitle.pickerScreen(page, on: Self.right, mark: .focused)
        #expect(state.panes.current.question == nil)
        #expect(state.shown == nil && state.layout.focused == Self.two)
        #expect(picker.page(terminalRows: Self.right.rows) == page)
        #expect(terminal.written.last == Data(screen.utf8))
        #expect(state.panes.pane(Self.one)?.shown?.window == PaneRig.notes)
        #expect(await Launch.sent(fake, state).isEmpty)
        PaneTicksTests.stopTicks(flow, &state)
    }

    @Test(
        "y is read as the picker reads it",
        arguments: [
            (SameWindowTests.yDown + SameWindowTests.yUp, true),
            (SameWindowTests.yUp, false), ("y", false),
        ])
    func yesAsPickerReads(_ keys: String, moves: Bool) async throws {
        let (flow, start) = PickerRig.steps()
        var state = try await Self.asking(flow, Split.kitty(start))
        try await flow.read(Data(Self.kittyEnter.utf8), &state)
        let question = state.panes.current.question

        try await flow.read(Data(keys.utf8), &state)

        // A lone release, and a tap a stall left behind, are no key.
        #expect(question != nil)
        #expect(state.panes.current.question == (moves ? nil : question))
        #expect((state.shown?.window == PaneRig.notes) == moves)
        PaneTicksTests.stopTicks(flow, &state)
    }

    @Test(
        "other keys do nothing while the question is open",
        arguments: ["a", "\r", "\u{03}", "\u{1D}o", "\u{1D}?", "\u{1B}[<0;50;5M"])
    func otherKeysNothing(_ keys: String) async throws {
        let fake = FakeLink([], then: .staysOpen)
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(over: fake, in: terminal)
        var state = try await Self.asked(flow, start)
        let question = state.panes.current.question
        var asked = state.picker
        let page = asked.page(terminalRows: Self.right.rows)
        let before = terminal.written.count

        try await Self.type(keys, flow, &state)

        var picker = state.picker
        #expect(question != nil && state.panes.current.question == question)
        #expect(picker.page(terminalRows: Self.right.rows) == page)
        #expect(state.layout.focused == Self.two && state.layout.panes.count == 2)
        #expect(!state.helpOpen && state.shown == nil)
        #expect(terminal.written.count == before)
        #expect(await Launch.sent(fake, state).isEmpty)
        PaneTicksTests.stopTicks(flow, &state)
    }

    // Owner question 6.
    @Test("prefix q still quits while the question is open")
    func prefixQuits() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = try await Self.asked(flow, start)
        state.stage = .session
        // Nothing reads the terminal here, so nothing could be drained.
        state.inputEnded = true

        let end = await Self.ending("\u{1D}q", flow, &state)
        await flow.cleanUp(state)

        #expect(end == .quit)
        #expect(fake.sent == [.hide(windowID: 7)])
    }

    @Test("a window the other pane waits on isn't asked about")
    func waitedNotAsked() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = try await Self.waiting(flow, start)

        try await flow.read(Data("\r".utf8), &state)

        #expect(state.panes.current.question == nil)
        #expect(state.shown?.window == PaneRig.notes)
        #expect(state.panes.pane(Self.one)?.shown?.waitsForFollow == true)
        #expect(await Launch.sent(fake, state) == [.show(Self.rightPane)])
        PaneTicksTests.stopTicks(flow, &state)
    }

    // Pin: the flow drops a question once its pane lets the window go
    // (SameWindowTests+Stale); one left anyway, made here by hand, still
    // shows the window as Enter does, and moves no share.
    @Test("y, were a question left after its pane let the window go, shows it here as usual")
    func yesAfterLetGo() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = try await Self.asked(flow, start)
        let acting = state.panes.act(on: Self.one)
        try #require(acting)
        state.shown = nil
        _ = state.panes.act(on: Self.two)
        await flow.admitFrames(state)
        let before = await Launch.sent(fake, state).count

        try await flow.read(Data("y".utf8), &state)

        #expect(state.panes.pane(Self.one)?.shown == nil)
        #expect(state.shown?.window == PaneRig.notes)
        #expect(Array(await Launch.sent(fake, state).dropFirst(before)) == [.show(Self.rightPane)])
        PaneTicksTests.stopTicks(flow, &state)
    }

    // Pin: 1.1 never asks; this fails only to compile until
    // SameWindowQuestion exists.
    @Test("one pane never asks")
    func onePaneNeverAsks() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = Self.legacy(start)
        state.picker.listed(PickerFlowTests.apps)
        let none: SameWindowQuestion? = nil

        try await flow.read(Data("\r".utf8), &state)

        #expect(state.panes.current.question == none)
        #expect(state.shown?.window == ShowRig.window)
        #expect(await Launch.sent(fake, state) == [.show(ShowRig.pane)])
        PaneTicksTests.stopTicks(flow, &state)
    }
}

extension SameWindowTests {
    // `start` read in legacy keys with splits on.
    static func legacy(_ start: ShowState) -> ShowState {
        var state = start
        state.splits = .on
        state.keys = PickerKeys(modes: ShowRig.legacy, splits: .on)
        return state
    }

    // `start`, in legacy keys with splits on unless it reads Kitty keys
    // already, split right: pane 1 shows `window` from the picker, with
    // `frame` drawn whole in the state and the terminal; pane 2 is
    // focused and current, its picker listing `window`'s app, on the
    // window list's 2 s.
    static func asking(
        _ flow: ShowFlow, _ start: ShowState, showing window: ResolvedWindow = PaneRig.notes,
        frame: Frame? = Loop.frame(1, windowID: 7)
    ) async throws -> ShowState {
        let modes = start.modes.keyboard == .kitty ? start : legacy(start)
        var state = await PaneRig.showing(window, in: one, PaneRig.split(modes), frame: frame)
        try await Split.drawFrames(flow, state)
        let focused = state.layout.focus(two)
        let acting = state.panes.act(on: two)
        try #require(focused && acting)
        state.picker.listed([window.app])
        state.schedule.need(WindowPicker.refreshInterval, for: two)
        return state
    }

    // `asking(flow, start)`, then Enter in pane 2: the question is open.
    static func asked(_ flow: ShowFlow, _ start: ShowState) async throws -> ShowState {
        var state = try await asking(flow, start)
        try await flow.read(Data("\r".utf8), &state)
        try #require(state.panes.current.question != nil)
        return state
    }

    // `asking(flow, start)` with pane 1's window 7 closed after its first
    // frame: pane 1 waits for the app's new window, and the inbox keeps
    // none of 7's frames.
    static func waiting(_ flow: ShowFlow, _ start: ShowState) async throws -> ShowState {
        var state = try await asking(flow, start)
        let acting = state.panes.act(on: one)
        try #require(acting)
        state.shown?.follow = .waiting(ticks: 0)
        _ = state.panes.act(on: two)
        await state.inbox.showFrames(of: state.panes.framedWindows)
        return state
    }

    // Reads `keys` as one read; a lone ESC, which the parser holds, is
    // then flushed as the idle timer would.
    static func type(_ keys: String, _ flow: ShowFlow, _ state: inout ShowState) async throws {
        try await flow.read(Data(keys.utf8), &state)
        if state.parser.flushDelay != nil {
            try await flow.handleIdle(state.idleToken, &state)
        }
    }

    // Reads `keys`: what the session ends with, if it ends.
    static func ending(_ keys: String, _ flow: ShowFlow, _ state: inout ShowState) async
        -> ShowEnd?
    {
        do throws(ShowEnd) {
            try await flow.read(Data(keys.utf8), &state)
        } catch {
            return error
        }

        return nil
    }

    // Pane 2's page with its question in the header, the right pane's
    // focused, as the flow draws it.
    static func questionPage(_ state: ShowState) -> String {
        var picker = state.picker
        var page = picker.page(terminalRows: right.rows)
        page.notice = state.panes.current.question?.notice(cells: 38)
        return PaneTitle.pickerScreen(page, on: right, mark: .focused)
    }

    // The text a page in `write` draws on its pane's title row, which
    // starts at `start`: after the canvas's second move there (it blanks
    // the row first), up to the next control sequence.
    static func titleText(_ write: Data, at start: String) -> String? {
        let parts = String(bytes: write, encoding: .utf8)?.components(separatedBy: start) ?? []
        guard parts.count > 2 else {
            return nil
        }

        return parts[2].components(separatedBy: "\u{1B}").first
    }

    // Posts `event`, runs the loop until it waits, then waits for the
    // write of any frame it drew.
    static func handle(_ event: ShowEvent, _ flow: ShowFlow, _ state: inout ShowState) async {
        await state.inbox.post(event)
        await HelpTests.loopUntilIdle(flow, &state)
        await flow.output.idle()
    }
}
