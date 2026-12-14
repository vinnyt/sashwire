import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias Loop = ShowFlowLoopTests

// Whole-terminal redraws draw every pane: a terminal resize, and the help
// closing. The terminal is split right (`PaneRig`): pane 1 on the left,
// focused, shows window 42, and pane 2 on the right shows window 7, each
// with frame 1 drawn whole. Driven a step at a time.
@Suite("Pane redraws", .timeLimit(.minutes(1)))
struct PaneRedrawTests {
    private static let one = ShowPane.firstID
    private static let two = PaneID(2)

    // 24 rows by 100 columns of 10 × 20-pixel cells: pane 1 has columns 0
    // to 48 and pane 2 columns 50 to 99, each a title row over 23 rows.
    private static let wider = TerminalWindowSize(
        rows: 24, columns: 100, pixelWidth: 1000, pixelHeight: 480)
    private static let widerSize = TerminalSize(
        columns: 100, rows: 24, cellWidth: 10, cellHeight: 20)
    private static let widerPanes = [
        PaneSize(windowID: 42, pixelWidth: 490, pixelHeight: 460),
        PaneSize(windowID: 7, pixelWidth: 500, pixelHeight: 460),
    ]

    // 6 rows by 15 columns: each half, of 7 columns, is too small for a
    // pane (`PaneLimits`). Pane 1 has columns 0 to 6, pane 2 columns 8 to
    // 14.
    private static let tiny = TerminalWindowSize(
        rows: 6, columns: 15, pixelWidth: 150, pixelHeight: 120)
    private static let tinySize = TerminalSize(columns: 15, rows: 6, cellWidth: 10, cellHeight: 20)
    private static let tinyPanes = [
        CellRect(column: 0, row: 0, columns: 7, rows: 6),
        CellRect(column: 8, row: 0, columns: 7, rows: 6),
    ]

    // The windows' sizes in the halves of `PickerRig.fullTerminal`.
    private static let fullPanes = [
        PaneSize(windowID: 42, pixelWidth: 390, pixelHeight: 460),
        PaneSize(windowID: 7, pixelWidth: 400, pixelHeight: 460),
    ]

    // 4 rows by 80 columns, split below: each half, of 2 rows, is too
    // small for a pane. Pane 1 has rows 0 and 1, pane 2 rows 2 and 3.
    private static let short = TerminalWindowSize(
        rows: 4, columns: 80, pixelWidth: 800, pixelHeight: 80)
    private static let shortSize = TerminalSize(columns: 80, rows: 4, cellWidth: 10, cellHeight: 20)
    private static let shortPanes = [
        CellRect(column: 0, row: 0, columns: 80, rows: 2),
        CellRect(column: 0, row: 2, columns: 80, rows: 2),
    ]

    // The windows' sizes in the halves of `PickerRig.fullTerminal` split
    // below: 80 columns by 11 rows under each title row.
    private static let stackedPanes = [
        PaneSize(windowID: 42, pixelWidth: 800, pixelHeight: 220),
        PaneSize(windowID: 7, pixelWidth: 800, pixelHeight: 220),
    ]

    // Every image deleted and the screen cleared, in one write.
    private static let wiped = Data((FrameDrawing.deleteImages + TerminalControl.clearScreen).utf8)

    @Test("a terminal resize redraws every pane and refits every shown window")
    func resizeRedrawsEveryPane() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(over: fake, in: terminal)
        var state = try await Self.twoPanes(flow, start)
        let before = terminal.written.count

        terminal.resize(to: .size(Self.wider))
        await Self.handle(.signal(.resize), flow, &state)

        let writes = Array(terminal.written.dropFirst(before))
        let size = Self.widerSize
        #expect(writes == (try Self.redrawn(state, in: size)))
        let halves = [
            CellRect(column: 0, row: 0, columns: 49, rows: 24),
            CellRect(column: 50, row: 0, columns: 50, rows: 24),
        ]
        #expect(Self.eachPaneIn(halves, Array(writes.dropFirst()), size))
        let sent = await LaunchListFlowTests.sent(fake, state)
        #expect(Loop.Resize.resizes(sent) == Self.widerPanes)
        #expect(try Self.placedLive(state, terminal, in: size))
        #expect(state.panes.current.id == Self.one)
    }

    // Pin: `redrawPanes` zeroes each pane's tiles on screen before it
    // draws the pane, so no frame's whole draw deletes every image again.
    @Test("where delete by id fails, a resize deletes every image once and draws each pane once")
    func wholeTerminalResize() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = try await Self.twoPanes(flow, start)
        state.deletes = .wholeTerminal
        let before = terminal.written.count

        terminal.resize(to: .size(Self.wider))
        await Self.handle(.signal(.resize), flow, &state)

        let writes = Array(terminal.written.dropFirst(before))
        let size = Self.widerSize
        let deletesAll = writes.filter {
            String(bytes: $0, encoding: .utf8)?.contains(FrameDrawing.deleteImages) == true
        }
        #expect(deletesAll.count == 1)
        #expect(writes == (try Self.redrawn(state, in: size)))
        #expect(try Self.placedLive(state, terminal, in: size))
    }

    @Test("opening the help deletes every image once and forgets every pane's frame")
    func openingForgetsFrames() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = try await Self.twoPanes(flow, start)
        let before = terminal.written.count

        try await flow.read(Data(HelpTests.helpKeys.utf8), &state)

        let writes = Array(terminal.written.dropFirst(before))
        #expect(writes == [FrameDrawing.deleteImages, HelpTests.screen].map { Data($0.utf8) })
        for id in [Self.one, Self.two] {
            let pane = try #require(state.panes.pane(id))
            #expect(pane.shown != nil)
            #expect(pane.shown?.sent == nil)
            #expect(pane.placedTiles == 0)
        }
        #expect(try Self.placedLive(state, terminal, in: PickerRig.fullTerminal))
        #expect(state.panes.current.id == Self.one)
    }

    @Test("closing the help redraws every pane")
    func closingRedrawsEveryPane() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = try await Self.twoPanes(flow, start)
        try await flow.read(Data(HelpTests.helpKeys.utf8), &state)
        let opened = terminal.written.count

        try await flow.read(Data("x".utf8), &state)
        // The frames are written in the background.
        await flow.output.idle()

        let writes = Array(terminal.written.dropFirst(opened))
        let size = PickerRig.fullTerminal
        let halves = [PaneRepliesTests.left, PaneRepliesTests.right]
        #expect(!state.helpOpen)
        #expect(writes == (try Self.redrawn(state, in: size)))
        #expect(Self.eachPaneIn(halves, Array(writes.dropFirst()), size))
        #expect(try Self.placedLive(state, terminal, in: size))
        #expect(state.panes.current.id == Self.one)
    }

    // Under the help no pane is drawn, not even a list that comes then
    // (`drawPicker(_:before:)`): its close draws what each pane shows by
    // then.
    @Test("closing the help draws a list that came while it was open")
    func closingDrawsListUnderHelp() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        // Pane 1 shows 42; pane 2's picker asks for the list, request 1.
        var state = await PaneRig.showing(
            ShowRig.window, in: Self.one, PaneRig.split(start), frame: Loop.frame(1))
        _ = state.panes.act(on: Self.two)
        await flow.ask(.list, &state)
        _ = state.panes.act(on: state.layout.focused)
        try await flow.read(Data(HelpTests.helpKeys.utf8), &state)
        let opened = terminal.written.count
        let apps = [AppFixtures.notes(7, "Groceries")]

        try await flow.handleServerMessage(.listReply(1, apps), &state)
        let underHelp = terminal.written.count
        try await flow.read(Data("x".utf8), &state)
        await flow.output.idle()

        let size = PickerRig.fullTerminal
        let right = try #require(state.layout.frames(in: size).first { $0.id == Self.two })
        let canvas = PaneCanvas(right, in: size)
        var listing = PickerRig.listing(apps)
        let page = Data(
            PaneTitle.pickerScreen(
                listing.page(terminalRows: canvas.rows), on: canvas, mark: .unfocused
            ).utf8)
        let writes = Array(terminal.written.dropFirst(opened))
        #expect(underHelp == opened)
        #expect(writes == (try Self.redrawn(state, in: size)))
        #expect(writes.last == page)
        #expect(DrawnCells(page, in: size).lie(in: PaneRepliesTests.right))
        #expect(state.panes.current.id == Self.one)
    }

    // Pin: 1.1 writes these bytes.
    @Test("with one pane, a resize writes what 1.1 writes")
    func onePaneResize() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(over: fake, in: terminal)
        var state = await PaneRig.showing(ShowRig.window, in: Self.one, start, frame: Loop.frame(1))

        terminal.resize(to: Loop.Resize.larger)
        await Self.handle(.signal(.resize), flow, &state)

        // As `Loop.Resize`'s "after a resize the last frame is drawn
        // again, whole, where it now fits".
        let size = TerminalSize(columns: 100, rows: 30, cellWidth: 10, cellHeight: 20)
        let placement = try #require(
            ShowGeometry.placement(frameWidth: 16, frameHeight: 10, in: .onePane(in: size)))
        let expected = [
            Loop.Resize.redraw(columns: 100), try Loop.drawing(Loop.frame(1), at: placement),
        ]
        #expect(terminal.written == expected)
        let sent = await LaunchListFlowTests.sent(fake, state)
        #expect(Loop.Resize.resizes(sent) == [Loop.Resize.largerPane])
    }

    // Review Focus 5.
    @Test("resized below the split minimum, no pane sends a resize, and growing refits")
    func belowSplitMinimum() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(over: fake, in: terminal)
        var state = try await Self.twoPanes(flow, start)
        let before = terminal.written.count

        terminal.resize(to: .size(Self.tiny))
        await Self.handle(.signal(.resize), flow, &state)
        let shrunk = Array(terminal.written.dropFirst(before))
        let sentShrunk = await LaunchListFlowTests.sent(fake, state)
        let placedShrunk = try Self.placedLive(state, terminal, in: Self.tinySize)
        terminal.resize(to: .size(ShowRig.fullSize))
        await Self.handle(.signal(.resize), flow, &state)

        // Shrunk: the screen wiped, then each pane's title row in its
        // cells, and no frame.
        #expect(Loop.Resize.resizes(sentShrunk).isEmpty)
        #expect(shrunk.first == Self.wiped)
        #expect(shrunk.count == 3)
        #expect(Self.eachPaneIn(Self.tinyPanes, Array(shrunk.dropFirst()), Self.tinySize))
        #expect(placedShrunk)
        // Grown: every shown window refitted, and every frame drawn again.
        let sent = await LaunchListFlowTests.sent(fake, state)
        #expect(Loop.Resize.resizes(sent) == Self.fullPanes)
        #expect(try Self.placedLive(state, terminal, in: PickerRig.fullTerminal))
        #expect(state.panes.ids.allSatisfy { (state.panes.pane($0)?.placedTiles ?? 0) > 0 })
    }

    // Review Focus 5, stacked: the halves run short of rows, not columns.
    @Test("stacked, resized below the split minimum, no pane sends a resize, and growing refits")
    func stackedBelowSplitMinimum() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(over: fake, in: terminal)
        var state = try await Self.twoPanes(flow, start, .below)
        let before = terminal.written.count

        terminal.resize(to: .size(Self.short))
        await Self.handle(.signal(.resize), flow, &state)
        let shrunk = Array(terminal.written.dropFirst(before))
        let sentShrunk = await LaunchListFlowTests.sent(fake, state)
        let placedShrunk = try Self.placedLive(state, terminal, in: Self.shortSize)
        terminal.resize(to: .size(ShowRig.fullSize))
        await Self.handle(.signal(.resize), flow, &state)

        // Shrunk: the screen wiped, then each pane's title row in its
        // cells, and no frame.
        #expect(Loop.Resize.resizes(sentShrunk).isEmpty)
        #expect(shrunk.first == Self.wiped)
        #expect(shrunk.count == 3)
        #expect(Self.eachPaneIn(Self.shortPanes, Array(shrunk.dropFirst()), Self.shortSize))
        #expect(placedShrunk)
        // Grown: every shown window refitted, and every frame drawn again.
        let sent = await LaunchListFlowTests.sent(fake, state)
        #expect(Loop.Resize.resizes(sent) == Self.stackedPanes)
        #expect(try Self.placedLive(state, terminal, in: PickerRig.fullTerminal))
        #expect(state.panes.ids.allSatisfy { (state.panes.pane($0)?.placedTiles ?? 0) > 0 })
    }

    // Pin: a pane leaving its window deletes only its own tiles
    // (`ShowPane.clearing(on:)`), so this holds already; it guards
    // against a whole-terminal redraw there.
    @Test("leaving a window in one pane never clears the screen")
    func leavingKeepsScreen() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = try await Self.twoPanes(flow, start)
        _ = state.panes.act(on: Self.two)
        let before = terminal.written.count

        try await flow.pickAnother(&state)

        let output = Self.output(of: terminal, after: before)
        #expect(state.shown == nil)
        #expect(!output.isEmpty)
        #expect(
            String(bytes: output, encoding: .utf8)?.contains(TerminalControl.clearScreen) == false)
        PaneTicksTests.stopTicks(flow, &state)
    }
}

extension PaneRedrawTests {
    // `start` split `axis`: pane 1 shows 42 and pane 2 shows 7, each with
    // frame 1 drawn whole in its pane: in the state (`PaneRig.showing`)
    // and in the terminal, as the flow draws a pane's first frame, with
    // none of its images to delete. Focus is on pane 1, the current pane.
    private static func twoPanes(
        _ flow: ShowFlow, _ start: ShowState, _ axis: SplitAxis = .right
    ) async throws -> ShowState {
        var state = await PaneRig.showing(
            ShowRig.window, in: one, PaneRig.split(start, axis), frame: Loop.frame(1))
        state = await PaneRig.showing(
            PaneRig.notes, in: two, state, frame: Loop.frame(1, windowID: 7))
        for id in state.panes.ids {
            let pane = try #require(state.panes.pane(id))
            let sent = try #require(pane.shown?.sent)
            let bytes = FrameDrawing.whole(
                sent.frame, at: sent.placement, band: pane.images,
                clearing: .ids(pane.images.ids(tiles: 0)))
            try await flow.write(try #require(bytes))
        }
        return state
    }

    // What drawing every pane of `state` again in `size` writes: every
    // image deleted and the screen cleared, then each pane in reading
    // order on its blank cells: a picker's page; a window's title row,
    // then its last frame drawn whole, with none of its images to delete.
    // Each title row takes its pane's mark (`PaneRig.mark(of:in:)`).
    private static func redrawn(_ state: ShowState, in size: TerminalSize) throws -> [Data] {
        var writes = [wiped]
        for frame in state.layout.frames(in: size) {
            let pane = try #require(state.panes.pane(frame.id))
            let canvas = PaneCanvas(frame, in: size)
            let mark = PaneRig.mark(of: frame.id, in: state)
            guard let shown = pane.shown else {
                var picker = pane.picker
                let page = PaneTitle.pickerScreen(
                    picker.page(terminalRows: canvas.rows), on: canvas, mark: mark)
                writes.append(Data(page.utf8))
                continue
            }

            let last = try #require(shown.lastFrame)
            let placement = try #require(
                ShowGeometry.placement(
                    frameWidth: Int(last.width), frameHeight: Int(last.height), in: frame))
            let drawing = FrameDrawing.whole(
                last, at: placement, band: pane.images, clearing: .ids(pane.images.ids(tiles: 0)))
            writes += [Data(shown.titleRow(on: canvas, mark: mark).utf8), try #require(drawing)]
        }
        return writes
    }

    // Whether `writes`, two a pane in `panes`' order (its title row, then
    // its frame) or one where it draws no frame, each touch only their
    // pane's cells in `size`: every write lies in one pane, and each pane
    // has one.
    private static func eachPaneIn(_ panes: [CellRect], _ writes: [Data], _ size: TerminalSize)
        -> Bool
    {
        let drawn = writes.map { DrawnCells($0, in: size) }
        let inOne = drawn.allSatisfy { cells in panes.contains { cells.lie(in: $0) } }
        let eachHas = panes.allSatisfy { pane in
            drawn.contains { !$0.cells.isEmpty && $0.lie(in: pane) }
        }
        return !drawn.isEmpty && inOne && eachHas
    }

    // Whether the images the terminal holds after all it was sent, read
    // in `size`, are exactly the tiles each pane counts on screen
    // (`ShowPane.placedTiles`).
    private static func placedLive(
        _ state: ShowState, _ terminal: FakeTerminal, in size: TerminalSize
    ) throws -> Bool {
        var placed: Set<UInt32> = []
        for id in state.panes.ids {
            let pane = try #require(state.panes.pane(id))
            placed.formUnion(pane.images.ids(tiles: pane.placedTiles))
        }
        return DrawnCells(output(of: terminal, after: 0), in: size).liveIDs == placed
    }

    // Posts `event`, runs the loop until it waits, then waits for the
    // write of any frame it drew.
    private static func handle(
        _ event: ShowEvent, _ flow: ShowFlow, _ state: inout ShowState
    ) async {
        await state.inbox.post(event)
        await HelpTests.loopUntilIdle(flow, &state)
        await flow.output.idle()
    }

    // The writes to `terminal` after its first `count`, as one.
    private static func output(of terminal: FakeTerminal, after count: Int) -> Data {
        terminal.written.dropFirst(count).reduce(Data(), +)
    }
}
