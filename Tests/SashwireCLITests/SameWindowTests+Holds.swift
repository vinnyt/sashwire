import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias Launch = LaunchListFlowTests
private typealias Split = PaneSplitTests

// Two panes hold one window id only while one waits for the app's new
// window: there pane 1 waits on 7, which closed, while pane 2 shows 7
// again (`SameWindowTests.waiting(_:_:)`, then Enter). The app's answers
// about 7 go to pane 2; a pane letting 7 go hides it only when no other
// pane has its frames; the waiting pane tells the app nothing of 7.
extension SameWindowTests {
    // Notes once it has a new window, 9, beside 7.
    static let renewed = AppEntry(
        pid: 200, bundleID: "com.apple.Notes", name: "Notes",
        windows: [AppFixtures.window(7, "Groceries"), AppFixtures.window(9, "Shopping")])

    // 100 columns split right: pane 1 has 49, pane 2 50 from column 50.
    static let wide = TerminalWindowSize(rows: 24, columns: 100, pixelWidth: 1000, pixelHeight: 480)

    // Ruling N3 (Task 15's case; Task 8 pinned the general one).
    @Test("the app's refusal of the show reaches the pane that sent it, not the waiting one")
    func refusalToSender() async throws {
        let (flow, start) = PickerRig.steps()
        var state = try await Self.shownTwice(flow, start)
        let refusal = ErrorReply(code: .noSuchWindow, message: "Groceries closed.", key: .window(7))

        try await flow.handleServerMessage(.error(refusal), &state)

        let second = try #require(state.panes.pane(Self.two))
        #expect(second.shown == nil)
        #expect(second.picker.notice == PickerNotice(text: "Groceries closed."))
        #expect(state.panes.pane(Self.one)?.shown?.waitsForFollow == true)
        PaneTicksTests.stopTicks(flow, &state)
    }

    // Ruling N3 (Task 15's case).
    @Test("the run's end hides a window two panes hold once")
    func hiddenOnce() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = try await Self.shownTwice(flow, start)
        state.stage = .session
        state.inputEnded = true
        // With a send under way the cleanup hides nothing: let the show
        // go out first.
        let sent = await Launch.sent(fake, state)

        let end = await Self.ending("\u{1D}q", flow, &state)
        await flow.cleanUp(state)

        #expect(end == .quit)
        #expect(sent == [.show(Self.rightPane)])
        #expect(Self.hides(fake.sent) == [.hide(windowID: 7)])
    }

    // Ruling from Task 6's review: that share has ended.
    @Test("a terminal resize sends no resize for a window the pane only waits on")
    func noResizeWhileWaiting() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(over: fake, in: terminal)
        var state = try await Self.shownTwice(flow, start)
        let before = await Launch.sent(fake, state).count

        terminal.resize(to: .size(Self.wide))
        await Self.handle(.signal(.resize), flow, &state)

        let sent = Array(await Launch.sent(fake, state).dropFirst(before))
        let refit = PaneSize(windowID: 7, pixelWidth: 500, pixelHeight: 460)
        #expect(state.terminal.columns == 100)
        #expect(sent == [.resize(refit)])
        PaneTicksTests.stopTicks(flow, &state)
    }

    // Carry-over from Task 12's review. Pane 2 has 7's frames, so closing
    // pane 1 hides nothing; closing pane 2 puts 7 back, as pane 1's share
    // ended when 7 closed. The pane left then fills the terminal and
    // tells the app its new size, as after any close.
    @Test(
        "closing a pane hides its window only when no other pane has its frames",
        arguments: [(PaneID(1), false), (PaneID(2), true)])
    func closeHidesUnlessFramed(_ closing: PaneID, hides: Bool) async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = try await Self.shownTwice(flow, start)
        let before = await Launch.sent(fake, state).count
        let focused = state.layout.focus(closing)
        let acting = state.panes.act(on: closing)
        try #require(focused && acting)

        try await flow.closePane(&state)

        let sent = Array(await Launch.sent(fake, state).dropFirst(before))
        #expect(Self.hides(sent) == (hides ? [.hide(windowID: 7)] : []))
        #expect(state.layout.panes.count == 1 && Split.agrees(state))
        PaneTicksTests.stopTicks(flow, &state)
    }

    @Test("following to the app's new window hides the closed one only when no other pane has it")
    func followHidesUnlessFramed() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = try await Self.shownTwice(flow, start)
        _ = state.panes.act(on: Self.one)
        await flow.ask(.list, &state)
        let before = await Launch.sent(fake, state).count

        try await flow.handleServerMessage(.listReply(1, [Self.renewed]), &state)

        let sent = Array(await Launch.sent(fake, state).dropFirst(before))
        let shown = PaneSize(windowID: 9, pixelWidth: 390, pixelHeight: 460)
        #expect(state.panes.pane(Self.one)?.shown?.window.window.id == 9)
        #expect(state.panes.pane(Self.two)?.shown?.window == PaneRig.notes)
        #expect(sent == [.show(shown)])
        PaneTicksTests.stopTicks(flow, &state)
    }

    // The hides among `messages`.
    static func hides(_ messages: [Message]) -> [Message] {
        messages.filter { message in
            guard case .hide = message else {
                return false
            }

            return true
        }
    }

    // `waiting(flow, start)`, then Enter in pane 2: pane 2 shows 7 again,
    // before its first frame, while pane 1 waits on it.
    static func shownTwice(_ flow: ShowFlow, _ start: ShowState) async throws -> ShowState {
        var state = try await waiting(flow, start)
        try await flow.read(Data("\r".utf8), &state)
        try #require(state.shown?.window == PaneRig.notes)
        return state
    }
}

// Where the question opens without the window list up, and its header's
// width.
extension SameWindowTests {
    @Test("a launch's first window another pane shows asks in place of the launch list")
    func launchAsks() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(over: fake, in: terminal)
        var state = try await Self.asking(flow, start)
        state.schedule.drop(Self.two)
        var launcher = Launch.listed
        let outcome = launcher.handle(.choose, terminalRows: Self.right.rows)
        state.launcher = launcher
        _ = try await flow.launchStep(outcome, &state)
        let before = terminal.written.count

        try await flow.handleServerMessage(
            .launchReply(1, AppFixtures.notes(7, "Groceries")), &state)

        let question = SameWindowQuestion(window: PaneRig.notes, other: Self.one)
        #expect(state.launcher == nil && state.shown == nil)
        #expect(state.panes.current.question == question)
        #expect(state.schedule.need(of: Self.two) == WindowPicker.refreshInterval)
        #expect(Array(terminal.written.dropFirst(before)) == [Data(Self.questionPage(state).utf8)])
        #expect(await Launch.sent(fake, state) == [Launch.launchNotes(1)])
        PaneTicksTests.stopTicks(flow, &state)
    }

    // Pane 1's 7 closes while pane 2 shows Notes' new window 9, the only
    // one: pane 1's follow passes over it (`PaneSkipTests`).
    @Test("a follow whose only new window another pane shows asks nothing, and waits on")
    func followWaitsOn() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = try await Self.waiting(flow, start)
        let nine = ResolvedWindow(app: Self.renewed, window: Self.renewed.windows[1])
        state = await PaneRig.showing(nine, in: Self.two, state, frame: nil)
        _ = state.panes.act(on: Self.one)
        state.schedule.need(WindowFollow.interval, for: Self.one)
        await flow.ask(.list, &state)

        try await flow.handleServerMessage(.listReply(1, [Self.renewed]), &state)

        let first = try #require(state.panes.pane(Self.one))
        #expect(first.shown?.window == PaneRig.notes)
        #expect(first.shown?.waitsForFollow == true)
        #expect(first.question == nil)
        #expect(state.schedule.need(of: Self.one) == WindowFollow.interval)
        #expect(await Launch.sent(fake, state) == [.listRequest(1)])
        PaneTicksTests.stopTicks(flow, &state)
    }

    // Review Focus 4.
    @Test("a hostile app name is fitted to the pane and the answer keys stay")
    func hostileName() async throws {
        let name = "\u{1B}[31m" + String(repeating: "漢", count: 30) + "\u{07}"
        let entry = AppFixtures.window(7, "Groceries")
        let app = AppEntry(pid: 200, bundleID: "com.apple.Notes", name: name, windows: [entry])
        let window = ResolvedWindow(app: app, window: entry)
        // 21 columns split right: two panes of 10, the right from column 11.
        let size = TerminalSize(columns: 21, rows: 24, cellWidth: 10, cellHeight: 20)
        let cells = CellRect(column: 11, row: 0, columns: 10, rows: 24)
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = try await Self.asking(flow, start, showing: window, frame: nil)
        state.terminal = size

        try await flow.read(Data("\r".utf8), &state)

        let write = try #require(terminal.written.last)
        let start11 = TerminalControl.moveCursor(row: 0, column: 11)
        let text = try #require(Self.titleText(write, at: start11))
        // 8 cells with ●: the name and the CLI's words are cut first.
        let cut = TerminalText.fitted(name + PaneText.otherPane, toCells: 2)
        #expect(text == cut + PaneText.answerOnly + PaneText.mark)
        #expect(text.hasSuffix(" [y/n] ●") && !text.contains("another"))
        #expect(!text.contains("\u{1B}") && !text.contains("\u{07}"))
        #expect(CellWidth.of(text) <= 10)
        #expect(DrawnCells(write, in: size).lie(in: cells))
        PaneTicksTests.stopTicks(flow, &state)
    }

    // 35 columns split right: pane 2 has 17, so 15 cells with ●.
    @Test("a resize fits the question again: [y/n] alone where the rest doesn't fit")
    func resizeRefits() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = try await Self.asked(flow, start)
        let narrow = TerminalWindowSize(rows: 24, columns: 35, pixelWidth: 350, pixelHeight: 480)

        terminal.resize(to: .size(narrow))
        await Self.handle(.signal(.resize), flow, &state)

        let start18 = TerminalControl.moveCursor(row: 0, column: 18)
        let text = try #require(
            terminal.written.compactMap { Self.titleText($0, at: start18) }.last)
        #expect(text.hasSuffix(" [y/n] ●") && !text.contains("Show here?"))
        #expect(CellWidth.of(text) == 17)
        PaneTicksTests.stopTicks(flow, &state)
    }

    @Test(
        "the question's notice asks Show here? where it fits, else [y/n] alone",
        arguments: [(40, true), (17, true), (16, false), (8, false)])
    func noticeFits(_ cells: Int, asksHere: Bool) {
        let question = SameWindowQuestion(window: PaneRig.notes, other: Self.one)

        let notice = question.notice(cells: cells)

        #expect(notice.text == "Notes is in another pane.")
        #expect(notice.suffix == (asksHere ? " Show here? [y/n]" : " [y/n]"))
    }

    // Carry-over from Task 14's review: one count for the title row and
    // the question.
    @Test(
        "a title row's text takes the columns less ●'s, but in one pane all of them",
        arguments: [
            (TitleMark.unmarked, 40, 40), (.focused, 40, 38), (.unfocused, 40, 38),
            (.focused, 1, 0),
        ])
    func textCells(_ mark: TitleMark, columns: Int, cells: Int) {
        let text = { String(repeating: "a", count: $0) }

        #expect(PaneTitle.textCells(columns: columns, mark: mark) == cells)
        #expect(CellWidth.of(PaneTitle.row(text, mark: mark, columns: columns)) <= max(columns, 0))
    }

    @Test("after n the picker reads the rest of the read")
    func restAfterNo() async throws {
        let (flow, start) = PickerRig.steps()
        var state = try await Self.asked(flow, start)

        try await flow.read(Data("na".utf8), &state)

        #expect(state.panes.current.question == nil)
        #expect(state.picker.list.query == "a")
        PaneTicksTests.stopTicks(flow, &state)
    }

    // As Enter on a window drops the rest of its read.
    @Test("after y the rest of the read is dropped")
    func restAfterYes() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = try await Self.asked(flow, start)

        try await flow.read(Data("ya".utf8), &state)

        #expect(state.shown?.window == PaneRig.notes)
        #expect(await Launch.sent(fake, state) == [.listRequest(1), .resize(Self.rightPane)])
        PaneTicksTests.stopTicks(flow, &state)
    }
}
