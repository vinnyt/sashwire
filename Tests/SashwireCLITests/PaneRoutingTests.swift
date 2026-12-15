import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias Loop = ShowFlowLoopTests

// Frames and the app's errors about a window go to the pane that shows
// the window, wherever focus is. The terminal is split right (`PaneRig`):
// pane 1 on the left, focused, shows window 42, and pane 2 on the right
// shows window 7, each with frame 1 drawn. Driven a step at a time.
@Suite("Pane routing", .timeLimit(.minutes(1)))
struct PaneRoutingTests {
    // How pane 2 moves on from window 7.
    enum MoveOn: CaseIterable {
        // Prefix w: back to its picker.
        case leaves

        // Window 7 closed: it waits for the app's new window.
        case waits
    }

    private static let one = ShowPane.firstID
    private static let two = PaneID(2)

    // Each pane's cells, its title row over its content, in
    // `PickerRig.fullTerminal`: columns 0 to 38, and 40 to 79.
    private static let left = CellRect(column: 0, row: 0, columns: 39, rows: 24)
    private static let right = CellRect(column: 40, row: 0, columns: 40, rows: 24)

    @Test("a frame goes to the pane showing its window, wherever focus is")
    func frameToItsPane() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = try await Self.twoPanes(flow, start)
        let before = terminal.written.count
        let frame = Loop.frame(2, windowID: 7)

        await Self.handle(.frame(frame), flow, &state)

        let drawn = DrawnCells(Self.output(of: terminal, after: before), in: PickerRig.fullTerminal)
        #expect(!drawn.cells.isEmpty)
        #expect(drawn.lie(in: Self.right))
        #expect(state.panes.pane(Self.two)?.shown?.lastFrame == frame)
        #expect(state.panes.pane(Self.one)?.shown?.lastFrame == Loop.frame(1))
    }

    @Test("a frame for a window no pane frames is dropped")
    func strayFrameDropped() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = try await Self.twoPanes(flow, start)
        let before = terminal.written.count
        // The inbox would drop it. Told to keep it, as it keeps every frame
        // before its first `showFrames(of:)`, it lets the flow drop it.
        await state.inbox.showFrames(of: [42, 7, 99])

        await Self.handle(.frame(Loop.frame(2, windowID: 99)), flow, &state)

        #expect(terminal.written.count == before)
        #expect(state.panes.pane(Self.one)?.shown?.lastFrame == Loop.frame(1))
        #expect(state.panes.pane(Self.two)?.shown?.lastFrame == Loop.frame(1, windowID: 7))
    }

    // Pane 2 shows 7 through the flow, so the inbox keeps what the flow
    // tells it to.
    @Test("every pane's window keeps its frames")
    func everyPaneKeepsFrames() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = await PaneRig.showing(
            ShowRig.window, in: Self.one, PaneRig.split(start), frame: Loop.frame(1))
        _ = state.panes.act(on: Self.two)
        try await flow.showWindow(PaneRig.notes, origin: .picker, &state)
        let shown = terminal.written.count

        await Self.handle(.frame(Loop.frame(2)), flow, &state)
        let first = terminal.written.count
        await Self.handle(.frame(Loop.frame(1, windowID: 7)), flow, &state)

        let terminalSize = PickerRig.fullTerminal
        let drawn42 = DrawnCells(
            Self.output(of: terminal, after: shown, upTo: first), in: terminalSize)
        let drawn7 = DrawnCells(Self.output(of: terminal, after: first), in: terminalSize)
        #expect(!drawn42.cells.isEmpty && drawn42.lie(in: Self.left))
        #expect(!drawn7.cells.isEmpty && drawn7.lie(in: Self.right))
        #expect(state.panes.pane(Self.one)?.shown?.lastFrame == Loop.frame(2))
        #expect(state.panes.pane(Self.two)?.shown?.lastFrame == Loop.frame(1, windowID: 7))
        PaneTicksTests.stopTicks(flow, &state)
    }

    @Test(
        "a pane moving on from its window keeps the other pane's frames",
        arguments: MoveOn.allCases)
    func movingOnKeepsOthers(_ moveOn: MoveOn) async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = try await Self.twoPanes(flow, start)
        _ = state.panes.act(on: Self.two)
        let shown = try #require(state.shown)
        switch moveOn {
        case .leaves:
            try await flow.pickAnother(&state)
        case .waits:
            try await flow.waitForNewWindow(after: shown, &state)
        }
        let before = terminal.written.count

        await Self.handle(.frame(Loop.frame(2)), flow, &state)

        let drawn = DrawnCells(Self.output(of: terminal, after: before), in: PickerRig.fullTerminal)
        #expect(!drawn.cells.isEmpty)
        #expect(drawn.lie(in: Self.left))
        #expect(state.panes.pane(Self.one)?.shown?.lastFrame == Loop.frame(2))
        PaneTicksTests.stopTicks(flow, &state)
    }

    // Review Focus 2 (first case).
    @Test("a frame for a window that closed and waits for its follow is dropped")
    func waitingFrameDropped() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = try await Self.twoPanes(flow, start)
        _ = state.panes.act(on: Self.two)
        let closed = try #require(state.shown)
        try await flow.waitForNewWindow(after: closed, &state)
        let before = terminal.written.count
        // As above: the inbox keeps 7's frames, so the flow must drop one.
        await state.inbox.showFrames(of: [42, 7])

        await Self.handle(.frame(Loop.frame(2, windowID: 7)), flow, &state)

        #expect(terminal.written.count == before)
        #expect(state.panes.pane(Self.one)?.shown?.lastFrame == Loop.frame(1))
        #expect(state.panes.pane(Self.two)?.shown?.lastFrame == Loop.frame(1, windowID: 7))
        PaneTicksTests.stopTicks(flow, &state)
    }

    @Test("one window's error changes only its pane, and keeps the other's images")
    func errorChangesItsPane() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = try await Self.twoPanes(flow, start)
        let before = terminal.written.count
        let failed = ErrorReply(code: .internal, message: "x", key: .window(7))

        try await flow.handleServerMessage(.error(failed), &state)

        let size = PickerRig.fullTerminal
        let drawn = DrawnCells(Self.output(of: terminal, after: before), in: size)
        let whole = DrawnCells(Self.output(of: terminal, after: 0), in: size)
        let one = try #require(state.panes.pane(Self.one))
        let two = try #require(state.panes.pane(Self.two))
        let oneIDs = Set(one.images.ids(tiles: one.placedTiles))
        #expect(two.shown == nil)
        #expect(two.picker.notice == PickerNotice(text: "x"))
        #expect(one.shown?.window == ShowRig.window)
        #expect(drawn.lie(in: Self.right))
        #expect(!oneIDs.isEmpty && oneIDs.isSubset(of: whole.liveIDs))
        // Band 1's ids of frame 1's 20 tiles in the right pane.
        #expect(drawn.deletedIDs == Array(65_568..<65_588))
        #expect(!drawn.deletesEveryImage)
        PaneTicksTests.stopTicks(flow, &state)
    }

    @Test("Stop all sharing takes every pane to its picker with the message")
    func stopAllSharing() async throws {
        let (flow, start) = PickerRig.steps()
        var state = try await Self.twoPanes(flow, start)
        let message = "Sharing was stopped at the Mac."

        for windowID: UInt32 in [42, 7] {
            let stopped = ErrorReply(code: .internal, message: message, key: .window(windowID))
            try await flow.handleServerMessage(.error(stopped), &state)
        }

        for id in [Self.one, Self.two] {
            let pane = try #require(state.panes.pane(id))
            #expect(pane.shown == nil)
            #expect(pane.picker.notice == PickerNotice(text: message))
        }
        PaneTicksTests.stopTicks(flow, &state)
    }

    // 1.1 ends the run here too, over its one pane. Beside another pane,
    // 1.1's routing read only the focused pane's window, 42, and dropped
    // the error.
    @Test("remote viewing turned off still ends the run")
    func remoteViewingOffEnds() async throws {
        let (flow, start) = PickerRig.steps()
        var state = try await Self.twoPanes(flow, start)
        let refusal = WindowHintTests.Errors.remoteViewingOff.keyed(.window(7))

        var end: ShowEnd?
        do throws(ShowEnd) {
            try await flow.handleServerMessage(.error(refusal), &state)
        } catch {
            end = error
        }

        #expect(end == .failed(.server(refusal)))
    }

    @Test("a pane beside another that drew nothing writes nothing when it leaves")
    func emptyLeaveWritesNothing() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = try await Self.twoPanes(flow, start, frameIn2: nil)
        _ = state.panes.act(on: Self.two)

        try await flow.pickAnother(&state)

        #expect(state.shown == nil)
        #expect(!terminal.written.contains(Data()))
        PaneTicksTests.stopTicks(flow, &state)
    }

    // `start` split right: pane 1 shows 42 with frame 1, pane 2 shows 7
    // with `frameIn2`, if any. Each frame is drawn whole in its pane: in
    // the state (`PaneRig.showing`) and in the terminal, as the flow
    // draws a pane's first frame, with none of its images to delete.
    // Focus is on pane 1, the current pane.
    private static func twoPanes(
        _ flow: ShowFlow, _ start: ShowState, frameIn2: Frame? = Loop.frame(1, windowID: 7)
    ) async throws -> ShowState {
        var state = await PaneRig.showing(
            ShowRig.window, in: one, PaneRig.split(start), frame: Loop.frame(1))
        state = await PaneRig.showing(PaneRig.notes, in: two, state, frame: frameIn2)
        for id in state.panes.ids {
            let pane = try #require(state.panes.pane(id))
            guard let sent = pane.shown?.sent else {
                continue
            }

            let bytes = FrameDrawing.whole(
                sent.frame, at: sent.placement, band: pane.images, clearing: .ids(0..<0))
            try await flow.write(try #require(bytes))
        }
        return state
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

    // The writes to `terminal` after its first `count`, up to its
    // `end`-th, or all of them, as one.
    private static func output(of terminal: FakeTerminal, after count: Int, upTo end: Int? = nil)
        -> Data
    {
        let written = terminal.written
        return written[count..<(end ?? written.count)].reduce(Data(), +)
    }
}
