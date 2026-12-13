import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias Loop = ShowFlowLoopTests

// A session's whole output, read as a terminal reads it, while its pane
// sits beside another: nothing it draws or deletes may reach the other
// pane. No run splits its layout until increment 3; the test does, and
// focuses pane 1, on the left. Driven a step at a time.
@Suite("Pane bounds in the flow", .timeLimit(.minutes(1)))
struct PaneBoundsFlowTests {
    // The left pane's cells: its title row over its content, columns 0 to
    // 38 of `PickerRig.fullTerminal`.
    private static let left = CellRect(column: 0, row: 0, columns: 39, rows: 24)

    // Posts `event`, runs the loop until it waits, then waits for the
    // write of any frame it drew.
    private static func handle(_ event: ShowEvent, _ flow: ShowFlow, _ state: inout ShowState)
        async
    {
        await state.inbox.post(event)
        await HelpTests.loopUntilIdle(flow, &state)
        await flow.output.idle()
    }

    @Test("in a pane beside another, frames, back to the picker and the window again stay in it")
    func staysInPane() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var split = start
        // It deletes by id, as `PaneRig.split` does, whatever
        // `ImageDeletes.chosen` is.
        split.deletes = .byID
        let outcome = split.layout.split(.right, newPane: PaneID(2), in: PickerRig.fullTerminal)
        let focused = split.layout.focus(ShowPane.firstID)
        var state = await HelpTests.showing(split, origin: .picker, frame: nil)

        // Frame 2 changes every tile of frame 1, so it is drawn as tiles.
        await Self.handle(.frame(Loop.frame(1)), flow, &state)
        await Self.handle(.frame(Loop.frame(2)), flow, &state)
        try await flow.pickAnother(&state)
        await state.inbox.post(.server(.listReply(1, PickerFlowTests.apps)))
        await Self.handle(.input(Data("\r".utf8)), flow, &state)

        let output = terminal.written.reduce(Data(), +)
        let drawn = DrawnCells(output, in: PickerRig.fullTerminal)
        #expect(outcome == .split)
        #expect(focused)
        #expect(drawn.lie(in: Self.left))
        // Something was drawn there: frame 1's first tile, at the top left
        // of Placement(column: 0, row: 6, columns: 39, rows: 12), and the
        // window's title.
        #expect(drawn.cells.contains(DrawnCells.Cell(column: 0, row: 6)))
        #expect(String(bytes: output, encoding: .utf8)?.contains("GitHub") == true)
        #expect(!drawn.deletesEveryImage)
        // Frame 1 is 15 tiles there, deleted once, on leaving.
        #expect(drawn.deletedIDs == Array(32..<47))
        #expect(state.shown?.window == ShowRig.window)
    }
}
