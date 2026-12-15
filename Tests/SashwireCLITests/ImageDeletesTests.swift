import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias Loop = ShowFlowLoopTests

// How a pane beside another takes its images off the screen
// (`ShowState.deletes`): by its own ids, or, where a terminal's delete by
// id fails, by deleting every image and drawing every other pane's last
// frame again. The terminal is split right (`PaneRig`): pane 1 on the
// left, focused, shows window 42, and pane 2 on the right shows window 7,
// each with frame 1 drawn whole. Driven a step at a time.
@Suite("Image deletes", .timeLimit(.minutes(1)))
struct ImageDeletesTests {
    private static let one = ShowPane.firstID
    private static let two = PaneID(2)

    // Pane 1's columns, 0 to 38 of `PickerRig.fullTerminal`; its title row
    // is row 0 of them.
    private static let leftColumns = 39

    // Every image deleted, in a write of its own.
    private static let deleted = Data(FrameDrawing.deleteImages.utf8)

    // A frame of window `windowID` of another size than `Loop.frame`'s
    // 16 × 10 pixels, as after a refit: it is placed anew, so drawn whole.
    private static func refitted(windowID: UInt32) -> Frame {
        Frame(
            windowID: windowID, sequence: 2, width: 20, height: 10, bytesPerRow: 80,
            dirtyRects: [], pixels: Data(repeating: 2, count: 800))
    }

    // Pin: a pane beside another already deleted only its own tiles as it
    // left its window (`ShowPane.clearing(on:)`); by id, it still does.
    @Test("by id: leaving pane 2's window deletes only its ids")
    func byIDLeaves() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = try await Self.twoPanes(flow, start, deleting: .byID)
        let twoIDs = try Self.placedIDs(Self.two, state)
        _ = state.panes.act(on: Self.two)
        let before = terminal.written.count

        try await flow.pickAnother(&state)

        let size = PickerRig.fullTerminal
        let drawn = DrawnCells(Self.output(of: terminal, after: before), in: size)
        let whole = DrawnCells(Self.output(of: terminal, after: 0), in: size)
        let oneIDs = try Self.placedIDs(Self.one, state)
        #expect(!drawn.deletesEveryImage)
        #expect(!twoIDs.isEmpty && Set(drawn.deletedIDs) == twoIDs)
        #expect(!oneIDs.isEmpty && oneIDs.isSubset(of: whole.liveIDs))
        #expect(try Self.placedLive(state, terminal))
        PaneTicksTests.stopTicks(flow, &state)
    }

    @Test(
        "whole terminal: leaving pane 2's window deletes every image and draws pane 1's frame again"
    )
    func wholeTerminalLeaves() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = try await Self.twoPanes(flow, start, deleting: .wholeTerminal)
        _ = state.panes.act(on: Self.two)
        let before = terminal.written.count

        try await flow.pickAnother(&state)
        await flow.output.idle()

        let writes = Array(terminal.written.dropFirst(before))
        let output = writes.reduce(Data(), +)
        let size = PickerRig.fullTerminal
        let drawn = DrawnCells(output, in: size)
        let whole = DrawnCells(Self.output(of: terminal, after: 0), in: size)
        let redrawn = try Self.drawnWhole(Loop.frame(1), in: Self.one, state)
        let oneIDs = try Self.placedIDs(Self.one, state)
        // Every image deleted, then pane 1's frame drawn whole in its own
        // cells with its own ids; then pane 2's picker.
        #expect(Array(writes.prefix(2)) == [Self.deleted, redrawn])
        #expect(writes.count == 3)
        #expect(DrawnCells(redrawn, in: size).lie(in: PaneRepliesTests.left))
        #expect(drawn.deletesEveryImage)
        #expect(drawn.deletedIDs.isEmpty)
        #expect(!oneIDs.isEmpty && oneIDs.isSubset(of: whole.liveIDs))
        #expect(try Self.placedLive(state, terminal))
        // Text stays: no clear, and nothing on pane 1's title row.
        let text = try #require(String(bytes: output, encoding: .utf8))
        #expect(!text.contains(TerminalControl.clearScreen))
        #expect(!drawn.cells.contains { $0.row == 0 && $0.column < Self.leftColumns })
        PaneTicksTests.stopTicks(flow, &state)
    }

    @Test("whole terminal: a refit's new placement in pane 2 redraws pane 1's images too")
    func wholeTerminalRefit() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = try await Self.twoPanes(flow, start, deleting: .wholeTerminal)
        let before = terminal.written.count
        let refit = Self.refitted(windowID: 7)

        await Self.handle(.frame(refit), flow, &state)

        let size = PickerRig.fullTerminal
        let expected = [
            Self.deleted, try Self.drawnWhole(Loop.frame(1), in: Self.one, state),
            try Self.drawnWhole(refit, in: Self.two, state),
        ]
        #expect(Array(terminal.written.dropFirst(before)) == expected)
        #expect(DrawnCells(expected[1], in: size).lie(in: PaneRepliesTests.left))
        #expect(DrawnCells(expected[2], in: size).lie(in: PaneRepliesTests.right))
        #expect(state.panes.pane(Self.two)?.shown?.lastFrame == refit)
        #expect(try Self.placedLive(state, terminal))
    }

    // Its images went with every other one, so its next frame has nothing
    // on screen to be compared with, even at its old size and placement.
    @Test("whole terminal: after a refit that can't be drawn, pane 2's next frame is drawn whole")
    func wholeTerminalUndrawnRefit() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = try await Self.twoPanes(flow, start, deleting: .wholeTerminal)
        // 20 pixels wide, with rows too short for them.
        let broken = Frame(
            windowID: 7, sequence: 2, width: 20, height: 10, bytesPerRow: 40, dirtyRects: [],
            pixels: Data(repeating: 2, count: 400))
        let again = Loop.frame(1, windowID: 7)

        await Self.handle(.frame(broken), flow, &state)
        let before = terminal.written.count
        await Self.handle(.frame(again), flow, &state)

        let redrawn = try Self.drawnWhole(again, in: Self.two, state)
        #expect(Array(terminal.written.dropFirst(before)) == [redrawn])
        #expect(try Self.placedLive(state, terminal))
    }

    // Pin: 1.1 writes these bytes; this fails only to compile until ImageDeletes exists.
    @Test(
        "with one pane, both policies write what 1.1 writes",
        arguments: [ImageDeletes.byID, .wholeTerminal])
    func onePane(_ deletes: ImageDeletes) async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = await PaneRig.showing(ShowRig.window, in: Self.one, start, frame: Loop.frame(1))
        state.deletes = deletes
        let refit = Self.refitted(windowID: 42)

        await Self.handle(.frame(refit), flow, &state)
        try await flow.pickAnother(&state)

        // 1.1's: the refit drawn whole after deleting every image, in one
        // update; leaving the window deletes every image; then the picker.
        let placement = try #require(
            ShowGeometry.placement(
                frameWidth: 20, frameHeight: 10, in: .onePane(in: PickerRig.fullTerminal)))
        let expected = [
            try Loop.drawing(refit, at: placement), Self.deleted,
            Data(PickerRig.screen(state.picker).utf8),
        ]
        #expect(terminal.written == expected)
        flow.stopTicker(&state)
    }

    // Pin: opening the help zeroes every pane's tiles on screen
    // (`openHelp(_:)`), so no clear under it deletes every image; this
    // fails only to compile until ImageDeletes exists.
    @Test("whole terminal: a pane leaving its window under the help writes nothing")
    func underHelp() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = try await Self.twoPanes(flow, start, deleting: .wholeTerminal)
        try await flow.read(Data(HelpTests.helpKeys.utf8), &state)
        let opened = terminal.written.count
        let failed = ErrorReply(code: .internal, message: "x", key: .window(7))

        try await flow.handleServerMessage(.error(failed), &state)

        #expect(state.helpOpen)
        #expect(state.panes.pane(Self.two)?.shown == nil)
        #expect(terminal.written.count == opened)
        PaneTicksTests.stopTicks(flow, &state)
    }
}

extension ImageDeletesTests {
    // `start` split right, deleting images as `deletes` says: pane 1 shows
    // 42 and pane 2 shows 7, each with frame 1 drawn whole in its pane: in
    // the state (`PaneRig.showing`) and in the terminal, as the flow draws
    // a pane's first frame, with none of its images to delete. Focus is on
    // pane 1, the current pane.
    private static func twoPanes(
        _ flow: ShowFlow, _ start: ShowState, deleting deletes: ImageDeletes
    ) async throws -> ShowState {
        var split = PaneRig.split(start)
        split.deletes = deletes
        var state = await PaneRig.showing(ShowRig.window, in: one, split, frame: Loop.frame(1))
        state = await PaneRig.showing(
            PaneRig.notes, in: two, state, frame: Loop.frame(1, windowID: 7))
        for id in state.panes.ids {
            let sent = try #require(state.panes.pane(id)?.shown?.sent)
            try await flow.write(try drawnWhole(sent.frame, in: id, state))
        }
        return state
    }

    // What drawing `frame` whole in pane `id` of `state` writes: at its
    // placement in the pane's content in `state.terminal`, with the pane's
    // ids, and none of its images to delete.
    private static func drawnWhole(_ frame: Frame, in id: PaneID, _ state: ShowState) throws
        -> Data
    {
        let pane = try #require(state.panes.pane(id))
        let cells = try #require(state.layout.frames(in: state.terminal).first { $0.id == id })
        let placement = try #require(
            ShowGeometry.placement(
                frameWidth: Int(frame.width), frameHeight: Int(frame.height), in: cells))
        return try #require(
            FrameDrawing.whole(
                frame, at: placement, band: pane.images,
                clearing: .ids(pane.images.ids(tiles: 0))))
    }

    // The ids of the tiles pane `id` counts on screen
    // (`ShowPane.placedTiles`).
    private static func placedIDs(_ id: PaneID, _ state: ShowState) throws -> Set<UInt32> {
        let pane = try #require(state.panes.pane(id))
        return Set(pane.images.ids(tiles: pane.placedTiles))
    }

    // Whether the images the terminal holds after all it was sent are
    // exactly the tiles each pane counts on screen.
    private static func placedLive(_ state: ShowState, _ terminal: FakeTerminal) throws -> Bool {
        var placed: Set<UInt32> = []
        for id in state.panes.ids {
            placed.formUnion(try placedIDs(id, state))
        }
        return DrawnCells(output(of: terminal, after: 0), in: state.terminal).liveIDs == placed
    }

    // Posts `event`, runs the loop until it waits, then waits for the
    // write of any frame it drew.
    private static func handle(_ event: ShowEvent, _ flow: ShowFlow, _ state: inout ShowState)
        async
    {
        await state.inbox.post(event)
        await HelpTests.loopUntilIdle(flow, &state)
        await flow.output.idle()
    }

    // The writes to `terminal` after its first `count`, as one.
    private static func output(of terminal: FakeTerminal, after count: Int) -> Data {
        terminal.written.dropFirst(count).reduce(Data(), +)
    }
}
