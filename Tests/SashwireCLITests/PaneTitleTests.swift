import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias Loop = ShowFlowLoopTests
private typealias SGR = PickerText.SGR

// The mark on a pane's title row (`TitleMark`): none in one pane, as 1.1
// draws it; ● at the end of the focused pane's; every other pane's
// dimmed. Beside other panes the text is cut to the columns less ●'s
// cells, marked or not, so a title doesn't shift when focus moves.
@Suite("Pane titles", .timeLimit(.minutes(1)))
struct PaneTitleTests {
    // What window 42's title row says.
    enum Row: CaseIterable {
        // Its title, then the hint for 2 new windows.
        case hint

        // Its title, then " closed": it waits for the app's new window.
        case closed
    }

    private static let one = ShowPane.firstID
    private static let two = PaneID(2)

    // The fixtures' left pane, 39 columns wide, and right pane, 40
    // columns from column 40.
    private static let left = PaneCanvas(PaneFixtures.left, in: PaneFixtures.terminal)
    private static let right = PaneCanvas(PaneFixtures.right, in: PaneFixtures.terminal)

    // Where the right pane's rows start: its title row's first cell.
    private static let rightStart = TerminalControl.moveCursor(row: 0, column: 40)

    // A window title that would turn text red, then 40 wide characters, a
    // BEL and a combining mark.
    private static let hostile =
        "\u{1B}[31m" + String(repeating: "漢", count: 40) + "\u{07}" + "\u{301}"

    // Kitty keys, as PaneFocusTests reads them: the prefix, then o, then
    // Left; x going down, then y.
    private static let prefix = "\u{1B}[93;5u"
    private static let nextPane = prefix + "\u{1B}[111;;111u"
    private static let leftPane = prefix + "\u{1B}[1;1:1D"
    private static let x = "\u{1B}[120;;120u"
    private static let y = "\u{1B}[121;;121u"

    // Pin: 1.1's row; this fails only to compile until TitleMark exists.
    @Test("one pane: the title row is 1.1's")
    func onePane() {
        var shown = Self.shown(ShowRig.window)
        shown.extraWindows = 2
        let text = { WindowTitle.row(ShowRig.title, extra: 2, columns: $0) }

        let row = shown.titleRow(on: .whole(columns: 80, rows: 24), mark: .unmarked)

        #expect(PaneTitle.row(text, mark: .unmarked, columns: 80) == text(80))
        #expect(row == TerminalControl.drawRow(0, text(80)))
    }

    @Test("no mark in one pane; focused for the focused pane, else unfocused")
    func titleMark() {
        let (_, start) = PickerRig.steps()
        var state = start
        let alone = state.titleMark
        state = PaneRig.split(state)
        let focused = state.titleMark
        let acting = state.panes.act(on: Self.two)

        #expect(acting)
        #expect([alone, focused, state.titleMark] == [.unmarked, .focused, .unfocused])
    }

    // Review Focus 4.
    @Test(
        "the text is cut first, so ● always shows",
        arguments: [10, 12, 39], Row.allCases)
    func markAlwaysShows(columns: Int, row: Row) throws {
        let window = AppFixtures.window(42, Self.hostile)
        var shown = Self.shown(
            ResolvedWindow(app: AppFixtures.app("Safari", windows: [window]), window: window))
        shown.extraWindows = 2
        if row == .closed {
            shown.follow = .waiting(ticks: 0)
        }
        let cells = CellRect(column: 40, row: 0, columns: columns, rows: 24)
        let canvas = PaneCanvas(cells: cells, in: PaneFixtures.terminal)

        let drawn = shown.titleRow(on: canvas, mark: .focused)

        let text = try #require(drawn.components(separatedBy: Self.rightStart).last)
        let title = shown.window.title
        let cut =
            switch row {
            case .hint: WindowTitle.row(title, extra: 2, columns: columns - 2)
            case .closed:
                WindowTitle.row(title, suffix: WindowPicker.closedSuffix, columns: columns - 2)
            }
        #expect(text == cut + " ●")
        #expect(CellWidth.of(text) <= columns)
        // No ESC but the canvas's cursor moves; no BEL.
        #expect(drawn == canvas.row(0, text))
        #expect(!text.contains("\u{1B}") && !text.contains("\u{07}"))
        #expect(DrawnCells(drawn, in: PaneFixtures.terminal).lie(in: Self.titleCells(of: cells)))
    }

    // Review Focus 5: a terminal below the split minimum.
    @Test("a pane too narrow for ● draws nothing past its columns", arguments: [0, 1])
    func tooNarrowForMark(columns: Int) {
        let cells = CellRect(column: 40, row: 0, columns: columns, rows: 24)
        let canvas = PaneCanvas(cells: cells, in: PaneFixtures.terminal)
        let text = { WindowTitle.row(Self.hostile, extra: 0, columns: $0) }

        let row = PaneTitle.row(text, mark: .focused, columns: columns)
        let drawn = PaneTitle.drawn(row, mark: .focused, on: canvas)

        #expect(CellWidth.of(row) <= columns)
        #expect(DrawnCells(drawn, in: PaneFixtures.terminal).lie(in: Self.titleCells(of: cells)))
    }

    @Test("an unfocused title is dimmed, without ●")
    func unfocusedDimmed() {
        let window = AppFixtures.window(42, Self.hostile)
        let shown = Self.shown(
            ResolvedWindow(app: AppFixtures.app("Safari", windows: [window]), window: window))
        let text = { WindowTitle.row(shown.window.title, extra: 0, columns: $0) }

        let drawn = shown.titleRow(on: Self.right, mark: .unfocused)

        // Cut to 38 columns, as the focused row's text is.
        #expect(drawn == SGR.dim + Self.right.row(0, text(38)) + SGR.reset)
        #expect(!text(38).contains("\u{1B}") && !drawn.contains("●"))
        #expect(
            PaneTitle.row(text, mark: .unfocused, columns: 40) + PaneText.mark
                == PaneTitle.row(text, mark: .focused, columns: 40))
        #expect(
            PaneTitle.drawn("Safari", mark: .focused, on: Self.right) == Self.right.row(0, "Safari")
        )
    }

    @Test(
        "a picker pane's first row takes the mark the same way",
        arguments: [TitleMark.unmarked, .focused, .unfocused])
    func pickerMark(_ mark: TitleMark) {
        let page = Self.page(notice: WindowPicker.closedNotice("Safari — " + Self.hostile))

        let screen = PaneTitle.pickerScreen(page, on: Self.right, mark: mark)

        // The notice is cut first, so " closed" stays, then ●.
        let header = PickerText.rowTexts(page, columns: 38, rows: 1)[0]
        let rest = PickerText.rowTexts(page, columns: 40, rows: 24).enumerated().dropFirst()
            .map { Self.right.row($0.offset, $0.element) }.joined()
        let expected =
            switch mark {
            case .unmarked: PickerText.screen(page, on: Self.right)
            case .focused: Self.right.row(0, header + " ●") + rest
            case .unfocused: SGR.dim + Self.right.row(0, header) + SGR.reset + rest
            }
        #expect(header.hasSuffix(" closed"))
        #expect(screen == expected)
        #expect(DrawnCells(screen, in: PaneFixtures.terminal).lie(in: Self.right.cells))
    }

    // Review Focus 4. As ShownWindowTests' and PickerTextTests.Pane's
    // leadingJoinerBeside do unmarked, now dimmed.
    @Test(
        "an unfocused right pane drops the joiner a title starts with",
        arguments: ["\u{301}", "\u{FE0F}", "\u{200D}"])
    func unfocusedJoiner(joiner: String) {
        let window = AppFixtures.window(7, "GitHub")
        let app = AppFixtures.app(joiner + "Safari", windows: [window])
        let page = Self.page(notice: WindowPicker.closedNotice(joiner + "Safari — GitHub"))

        let row = Self.shown(ResolvedWindow(app: app, window: window))
            .titleRow(on: Self.right, mark: .unfocused)
        let screen = PaneTitle.pickerScreen(page, on: Self.right, mark: .unfocused)

        let blank = String(repeating: " ", count: 40)
        let start = SGR.dim + Self.rightStart + blank + Self.rightStart
        #expect(row == start + "Safari — GitHub" + SGR.reset)
        #expect(screen.hasPrefix(start + "Safari — GitHub closed" + SGR.reset))
        #expect(DrawnCells(row, in: PaneFixtures.terminal).lie(in: PaneFixtures.right.title))
        #expect(DrawnCells(screen, in: PaneFixtures.terminal).lie(in: Self.right.cells))
    }
}

// The flow, with splits on, in a Kitty terminal of `PickerRig.fullTerminal`
// split right (`PaneRig`), driven a step at a time.
extension PaneTitleTests {
    @Test("in two panes the focused title shows ● and the other is dimmed")
    func twoPanesMarked() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = try await PaneSplitTests.oneWindow(flow, start)
        let before = terminal.written.count

        try await flow.read(Data(PaneSplitTests.splitRight.utf8), &state)
        await flow.output.idle()

        let writes = Array(terminal.written.dropFirst(before))
        var picker = try #require(state.panes.pane(Self.two)).picker
        let page = picker.page(terminalRows: Self.right.rows)
        let title = WindowTitle.row(ShowRig.title, extra: 0, columns: 37)
        let header = PickerText.rowTexts(page, columns: 38, rows: 1)[0]
        #expect(state.layout.focused == Self.two)
        #expect(writes.count == 4)
        #expect(writes.first == PaneSplitTests.wiped)
        #expect(
            writes.dropFirst().first == Data((SGR.dim + Self.left.row(0, title) + SGR.reset).utf8))
        let last = try #require(writes.last.flatMap { String(bytes: $0, encoding: .utf8) })
        #expect(last.hasPrefix(Self.right.row(0, header + " ●")))
        #expect(
            writes.last == Data(PaneTitle.pickerScreen(page, on: Self.right, mark: .focused).utf8))
        PaneTicksTests.stopTicks(flow, &state)
    }

    @Test("moving focus redraws both title rows and nothing else")
    func focusRedrawsTitles() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(over: fake, in: terminal)
        var state = await Self.twoPanes(start)

        try await flow.read(Data(Self.nextPane.utf8), &state)
        await flow.output.idle()

        let dimmed = Self.left.row(0, WindowTitle.row(ShowRig.title, extra: 0, columns: 37))
        let marked = Self.right.row(
            0, WindowTitle.row(PaneRig.notes.title, extra: 0, columns: 38) + " ●")
        let drawn = DrawnCells(terminal.written.reduce(Data(), +), in: PickerRig.fullTerminal)
        #expect(state.layout.focused == Self.two)
        #expect(terminal.written == [Data((SGR.dim + dimmed + SGR.reset).utf8), Data(marked.utf8)])
        // No image commands.
        #expect(drawn.deletedIDs.isEmpty && !drawn.deletesEveryImage && drawn.liveIDs.isEmpty)
        #expect(await LaunchListFlowTests.sent(fake, state) == [.raise(windowID: 7)])
    }

    @Test("moving focus to a picker draws its whole page again, marked")
    func focusRedrawsPicker() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = await PaneRig.showing(
            ShowRig.window, in: Self.one, Self.split(start), frame: Loop.frame(1))

        try await flow.read(Data(Self.nextPane.utf8), &state)

        var picker = try #require(state.panes.pane(Self.two)).picker
        let page = PaneTitle.pickerScreen(
            picker.page(terminalRows: Self.right.rows), on: Self.right, mark: .focused)
        let dimmed = Self.left.row(0, WindowTitle.row(ShowRig.title, extra: 0, columns: 37))
        #expect(terminal.written == [Data((SGR.dim + dimmed + SGR.reset).utf8), Data(page.utf8)])
    }

    // Carry-over from Task 10's review: the focus code draws nothing when
    // no focus moved.
    @Test("a pane key at an edge draws nothing")
    func edgeDrawsNothing() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(over: fake, in: terminal)
        var state = await Self.twoPanes(start)

        try await flow.read(Data(Self.leftPane.utf8), &state)

        #expect(state.layout.focused == Self.one)
        #expect(terminal.written.isEmpty)
        #expect(await LaunchListFlowTests.sent(fake, state).isEmpty)
    }

    // Carry-over from Task 10's review: the picker draws its page before a
    // pane key, as the read changed it (Task 10), and once for y; prefix o,
    // which moves nothing in one pane, adds no draw.
    @Test("in one pane prefix o between keys in the picker adds no draw")
    func onePaneNextPaneAddsNoDraw() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = PaneSplitTests.kitty(start)

        try await flow.read(Data((Self.x + Self.nextPane + Self.y).utf8), &state)

        let canvas = PaneCanvas.whole(columns: 80, rows: 24)
        var typed = WindowPicker()
        _ = typed.handle(.type("x"), terminalRows: canvas.rows)
        let first = PickerText.screen(typed.page(terminalRows: canvas.rows), on: canvas)
        var picker = state.picker
        let second = PickerText.screen(picker.page(terminalRows: canvas.rows), on: canvas)
        #expect(picker.list.query == "xy")
        #expect(terminal.written == [Data(first.utf8), Data(second.utf8)])
    }

    // The help covers every pane; its closing draws them all.
    @Test("under the help a focus change draws no title row")
    func focusUnderHelp() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = await Self.twoPanes(start)
        state.helpOpen = true

        let moved = state.layout.focus(Self.two)
        try await flow.changeFocus(from: Self.one, &state)

        #expect(moved)
        #expect(terminal.written.isEmpty)
    }
}

extension PaneTitleTests {
    // `window` shown from the picker, in legacy keys.
    private static func shown(_ window: ResolvedWindow) -> ShownWindow {
        ShownWindow(
            window: window, origin: .picker,
            forwarder: InputForwarder(windowID: window.window.id, keyboard: .legacy))
    }

    // A picker page with no lines and `notice` in its header.
    private static func page(notice: PickerNotice) -> PickerPage {
        PickerPage(
            title: "Sashwire — pick a window", counts: "", notice: notice, query: "",
            banner: nil, lines: [], selected: nil, top: 0, footer: "↑↓ move · Esc quit")
    }

    // The title row of a pane over `cells`: their first row.
    private static func titleCells(of cells: CellRect) -> CellRect {
        CellRect(column: cells.column, row: cells.row, columns: cells.columns, rows: 1)
    }

    // `start` split right (`PaneRig.split(_:_:)`) in Kitty modes with
    // splits on (`PaneSplitTests.kitty(_:in:)`): both panes show their
    // pickers, and pane 1 has focus.
    private static func split(_ start: ShowState) -> ShowState {
        PaneRig.split(PaneSplitTests.kitty(start))
    }

    // `split(start)` with pane 1 showing 42 and pane 2 showing 7, each
    // with frame 1 drawn.
    private static func twoPanes(_ start: ShowState) async -> ShowState {
        let state = await PaneRig.showing(
            ShowRig.window, in: one, split(start), frame: Loop.frame(1))
        return await PaneRig.showing(
            PaneRig.notes, in: two, state, frame: Loop.frame(1, windowID: 7))
    }
}
