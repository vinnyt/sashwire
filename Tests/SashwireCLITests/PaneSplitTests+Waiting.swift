import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias Launch = LaunchListFlowTests

// No room to split over a pane waiting for the app's new window, with
// splits on: one pane, 12 columns wide, showed window 42 with frame 1
// drawn whole, and 42 closed (`waiting(_:_:)`). While the note lasts it
// wins over the closed notice; it ends on the pane's ticks, as over a
// window shown, and the closed notice comes back.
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

    @Test("while the pane waits, the note ends on its ticks and the closed notice comes back")
    func noteEndsWhileWaiting() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(over: fake, in: terminal)
        var state = try await Self.waiting(flow, start)
        let closedRow = try #require(terminal.written.last)
        try await flow.read(Data(Self.splitRight.utf8), &state)
        let noted = terminal.written.count

        // The first tick may come at once: the note ends at the second
        // (`WindowFollow.noticeEnds(atTick:)`).
        try await flow.tick(state.tickToken, &state)
        let firstTick = terminal.written.count
        try await flow.tick(state.tickToken, &state)

        #expect(firstTick == noted)
        #expect(Array(terminal.written.dropFirst(firstTick)) == [closedRow])
        #expect(state.shown?.note == nil)
        #expect(state.shown?.waitsForFollow == true)
        let inputs = ShowRig.inputs(await Launch.sent(fake, state))
        #expect(inputs.isEmpty)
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
