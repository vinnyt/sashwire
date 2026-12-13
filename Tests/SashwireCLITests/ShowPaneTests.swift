import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

@Suite("Show pane")
struct ShowPaneTests {
    // A session that has set nothing up yet.
    private let state = ShowRig.steps().1

    // A placement in the right pane's content of `PaneFixtures.terminal`,
    // over which a 16 × 10 frame is 20 tiles.
    private static let rightPlacement = Placement(column: 40, row: 6, columns: 40, rows: 13)

    // Window 42 shown, with `frame`, if any, the last drawn, at
    // `placement`.
    private static func shown(sent frame: Frame?, at placement: Placement) -> ShownWindow {
        var shown = ShownWindow(
            window: ShowRig.window, origin: .command,
            forwarder: InputForwarder(windowID: 42, keyboard: .legacy))
        shown.sent = frame.map { SentFrame(frame: $0, placement: placement) }
        return shown
    }

    // A picker session split right, with pane 1 focused again but pane 2
    // acted on. No run acts on a pane but the focused one until increment
    // 3; the tests do, so the event they post next must start on pane 1.
    private static func actingOnUnfocused() -> (ShowFlow, ShowState) {
        let (flow, start) = PickerRig.steps()
        var state = start
        let split = state.layout.split(.right, newPane: PaneID(2), in: PickerRig.fullTerminal)
        _ = state.layout.focus(ShowPane.firstID)
        _ = state.panes.add(PaneID(2))
        _ = state.panes.act(on: PaneID(2))
        #expect(split == .split)
        return (flow, state)
    }

    @Test("a session starts with one pane, which has focus")
    func onePane() {
        #expect(state.layout.panes == [ShowPane.firstID])
        #expect(state.layout.focused == ShowPane.firstID)
        #expect(state.panes.current.id == ShowPane.firstID)
    }

    @Test("what the session shows is its focused pane's")
    func forwards() {
        var state = state
        state.shown = ShownWindow(
            window: ShowRig.window, origin: .command,
            forwarder: InputForwarder(windowID: 42, keyboard: .legacy))
        state.picker.returnWindow = ShowRig.window
        state.launcher = LaunchPicker()

        #expect(state.panes.current.shown?.window == ShowRig.window)
        #expect(state.panes.current.picker.returnWindow == ShowRig.window)
        #expect(state.panes.current.launcher != nil)
    }

    @Test("the one pane's frame fills the terminal")
    func frameFills() {
        #expect(
            state.paneFrame(in: PaneFixtures.terminal)
                == PaneFrame(
                    id: ShowPane.firstID, title: CellRect(column: 0, row: 0, columns: 80, rows: 1),
                    content: CellRect(column: 0, row: 1, columns: 80, rows: 23),
                    contentPixels: PixelBox(x: 0, y: 20, width: 800, height: 460), isUsable: true))
    }

    // No run splits its layout until increment 3; the test does, to show
    // the size follows the focused pane, not the terminal or the first
    // pane. The split focuses the new pane; the session acts on it too.
    @Test("the pane size is the focused pane's content")
    func paneSize() {
        var state = state
        let whole = state.paneSize(windowID: 42, in: PaneFixtures.terminal)
        let split = state.layout.split(.right, newPane: PaneID(2), in: PaneFixtures.terminal)
        _ = state.panes.add(PaneID(2))
        _ = state.panes.act(on: PaneID(2))

        #expect(whole == ShowRig.pane)
        #expect(split == .split)
        #expect(
            state.paneSize(windowID: 42, in: PaneFixtures.terminal)
                == PaneSize(windowID: 42, pixelWidth: 400, pixelHeight: 460))
    }

    @Test("the one pane's canvas fills the terminal")
    func canvasFills() {
        #expect(state.canvas(in: PaneFixtures.terminal) == PaneCanvas.whole(columns: 80, rows: 24))
    }

    // As for the pane size, the test splits the layout and focuses the new
    // pane.
    @Test("the canvas is the focused pane's")
    func canvasFocused() {
        var state = state
        let split = state.layout.split(.right, newPane: PaneID(2), in: PaneFixtures.terminal)
        _ = state.panes.add(PaneID(2))
        _ = state.panes.act(on: PaneID(2))

        #expect(split == .split)
        #expect(
            state.canvas(in: PaneFixtures.terminal)
                == PaneCanvas(PaneFixtures.right, in: PaneFixtures.terminal))
    }

    @Test("a focused pane the layout lacks has a canvas with no cells")
    func canvasMissing() {
        var state = state
        _ = state.panes.add(PaneID(9))
        _ = state.panes.act(on: PaneID(9))

        let canvas = state.canvas(in: PaneFixtures.terminal)

        #expect(canvas.columns == 0)
        #expect(canvas.rows == 0)
        #expect(canvas.row(0, "x").isEmpty)
    }

    @Test("a session's pane draws with the lowest band")
    func lowestBand() {
        #expect(state.panes.current.images == .lowest)
    }

    // With a frame on screen, whose ids it could have deleted one by one.
    // A session's one pane fills the terminal at any size it measures,
    // even one of no columns or no rows.
    @Test(
        "a pane filling the terminal clears every image, as 1.1 does",
        arguments: [(0, 0), (1, 1), (80, 0), (0, 24), (80, 24)])
    func clearsAll(columns: Int, rows: Int) throws {
        let size = TerminalWindowSize(
            rows: rows, columns: columns, pixelWidth: columns * 10, pixelHeight: rows * 20)
        let (flow, fresh) = ShowRig.steps(in: FakeTerminal(.size(size)))
        var state = fresh
        let terminal = try flow.measure(&state)
        state.shown = Self.shown(
            sent: ShowFlowLoopTests.frame(1), at: ShowFlowLoopTests.fullPlacement)
        let pane = state.panes.current
        let canvas = state.canvas(in: terminal)

        #expect(canvas.fillsTerminal)
        #expect(pane.clearing(on: .whole(columns: columns, rows: rows)) == .all)
        #expect(pane.clearing(on: canvas) == .all)
    }

    @Test("a pane beside another clears the ids of the frame it drew last")
    func clearsOwnIDs() throws {
        let band = try #require(ImageBand(index: 1))
        var pane = ShowPane(id: PaneID(2), images: band)
        pane.shown = Self.shown(sent: ShowFlowLoopTests.frame(1), at: Self.rightPlacement)
        let right = PaneCanvas(PaneFixtures.right, in: PaneFixtures.terminal)

        #expect(pane.clearing(on: right) == .ids(65_568..<65_588))
    }

    // It shows no window, or one whose first frame isn't drawn yet.
    @Test("a pane beside another that drew nothing deletes nothing")
    func clearsNothing() throws {
        let band = try #require(ImageBand(index: 1))
        var pane = ShowPane(id: PaneID(2), images: band)
        let right = PaneCanvas(PaneFixtures.right, in: PaneFixtures.terminal)
        let empty = pane.clearing(on: right)
        pane.shown = Self.shown(sent: nil, at: Self.rightPlacement)

        #expect(empty.command.isEmpty)
        #expect(pane.clearing(on: right).command.isEmpty)
    }

    // The key typed reaches pane 1's picker, not pane 2's.
    @Test("every event starts on the focused pane", .timeLimit(.minutes(1)))
    func startsOnFocused() async {
        let (flow, start) = Self.actingOnUnfocused()
        var state = start

        await state.inbox.post(.input(Data("x".utf8)))
        await HelpTests.loopUntilIdle(flow, &state)

        #expect(state.panes.current.id == ShowPane.firstID)
        #expect(state.panes.pane(ShowPane.firstID)?.picker.list.query == "x")
        #expect(state.panes.pane(PaneID(2))?.picker.list.query.isEmpty == true)
    }

    // Events that don't go through input delivery: a frame no pane shows,
    // and an idle timer of a read before the loop's first.
    @Test(
        "an event that isn't input starts on the focused pane too", .timeLimit(.minutes(1)),
        arguments: [ShowEvent.frame(ShowFlowLoopTests.frame(1)), .inputIdle(0)])
    func otherStartsOnFocused(event: ShowEvent) async {
        let (flow, start) = Self.actingOnUnfocused()
        var state = start

        await state.inbox.post(event)
        await HelpTests.loopUntilIdle(flow, &state)

        #expect(state.panes.current.id == ShowPane.firstID)
    }
}
