import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias Launch = LaunchListFlowTests

// No room to split over a pane waiting for the app's new window, with
// splits on: one pane, 12 columns wide, showed window 42 with frame 1
// drawn whole, and 42 closed (`waiting(_:_:)`). The note wins over the
// closed notice, and the follow's ticks don't age it: it lasts until the
// wait ends.
extension PaneSplitTests {
    // 24 rows by 12 columns: too narrow to split, and too narrow for the
    // note, which is fitted.
    static let tight = TerminalSize(columns: 12, rows: 24, cellWidth: 10, cellHeight: 20)

    @Test("over a pane waiting for the app's new window, no room to split is the title row")
    func noRoomWhileWaiting() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(over: fake, in: terminal)
        var state = try await Self.waiting(flow, start)
        let layout = state.layout
        let before = terminal.written.count
        let sent = await Launch.sent(fake, state)

        try await flow.read(Data(Self.splitRight.utf8), &state)

        let fitted = TerminalText.fitted(PaneText.noRoom, toCells: Self.tight.columns)
        let note = TerminalControl.titleRow(fitted, columns: Self.tight.columns)
        #expect(fitted != PaneText.noRoom)
        #expect(Array(terminal.written.dropFirst(before)) == [Data(note.utf8)])
        #expect(state.layout == layout)
        #expect(Self.agrees(state))
        #expect(state.shown?.waitsForFollow == true)
        // Nothing to the window, nor to the app: no ups, no input.
        #expect(await Launch.sent(fake, state) == sent)
        PaneTicksTests.stopTicks(flow, &state)
    }

    @Test("while the pane waits, the note stays until the wait ends; then the picker opens")
    func noteLastsTheWait() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(over: fake, in: terminal)
        var state = try await Self.waiting(flow, start)
        let canvas = PaneCanvas.whole(columns: Self.tight.columns, rows: Self.tight.rows)
        let last = try #require((1...).first { WindowFollow.waitEnds(atTick: $0) })
        try await flow.read(Data(Self.splitRight.utf8), &state)
        let noted = terminal.written.count

        // Every follow tick short of the wait's end.
        for _ in 1..<last {
            try await flow.tick(state.tickToken, &state)
        }
        let row = try #require(state.shown).titleRow(on: canvas)
        let fitted = TerminalText.fitted(PaneText.noRoom, toCells: Self.tight.columns)
        #expect(last > 2)
        #expect(terminal.written.count == noted)
        #expect(row == TerminalControl.titleRow(fitted, columns: Self.tight.columns))
        #expect(state.shown?.note != nil)
        try await flow.tick(state.tickToken, &state)

        // The wait is over: the picker, with the closed notice, as 1.1's
        // follow opens it; the note went with the window.
        let notice = WindowPicker.closedNotice(ShowRig.window.title)
        var picker = state.picker
        let page = PickerText.screen(picker.page(terminalRows: canvas.rows), on: canvas)
        #expect(state.shown == nil)
        #expect(state.picker.notice == notice)
        #expect(terminal.written.last == Data(page.utf8))
        #expect(ShowRig.inputs(await Launch.sent(fake, state)).isEmpty)
        PaneTicksTests.stopTicks(flow, &state)
    }

    // A note set over a live window goes with it: the wait's title row,
    // drawn now and on any redraw until the wait ends, is the closed
    // notice.
    @Test("a split refused over a window that then closes shows the closed notice")
    func noteGoesWithClosedWindow() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(over: fake, in: terminal)
        var state = try await Self.oneWindow(flow, start, in: Self.tight)
        try await flow.read(Data(Self.splitRight.utf8), &state)
        let noted = terminal.written.count

        try await WindowFollowTests.close(flow, &state)

        let canvas = PaneCanvas.whole(columns: Self.tight.columns, rows: Self.tight.rows)
        let text = WindowTitle.row(
            ShowRig.title, suffix: WindowPicker.closedSuffix, columns: Self.tight.columns)
        let closed = TerminalControl.drawRow(0, text)
        #expect(text.hasSuffix(WindowPicker.closedSuffix))
        #expect(state.shown?.waitsForFollow == true)
        #expect(state.shown?.note == nil)
        #expect(Array(terminal.written.dropFirst(noted)) == [Data(closed.utf8)])
        #expect(try #require(state.shown).titleRow(on: canvas) == closed)
        PaneTicksTests.stopTicks(flow, &state)
    }
}

extension PaneSplitTests {
    // `oneWindow(flow, start, in: tight)`, then 42 closed after its first
    // frame: the pane waits for the app's new window, its closed notice
    // written last (`waitForNewWindow(after:_:)`).
    static func waiting(_ flow: ShowFlow, _ start: ShowState) async throws -> ShowState {
        var state = try await oneWindow(flow, start, in: tight)
        try await flow.waitForNewWindow(after: try #require(state.shown), &state)
        return state
    }
}
