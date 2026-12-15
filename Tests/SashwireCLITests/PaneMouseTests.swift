import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias Loop = ShowFlowLoopTests

// The mouse in a terminal split below (`PaneRig.split`): pane 1 on rows
// 0 to 11, pane 2 on rows 12 to 23, focused, in a picker listing
// `PickerFlowTests.apps`, unless a test says otherwise. Every test runs
// with cell reports and with pixel reports, in cells of 10 × 20 pixels.
@Suite("Pane mouse", .timeLimit(.minutes(1)))
struct PaneMouseTests {
    // A report's position, the cell size, and the 0-based cell it gives.
    struct Mapping: Sendable {
        let encoding: MouseEncoding
        let x: Int
        let y: Int
        let cell: CellSize
        let column: Int?
        let row: Int?
    }

    // A 0-based screen cell, and whether it lies in `pane`.
    struct Spot {
        let column: Int
        let row: Int
        let lies: Bool
    }

    static let encodings: [MouseEncoding] = [.cells, .pixels]

    private static let one = ShowPane.firstID
    private static let two = PaneID(2)
    private static let cell = CellSize(width: 10, height: 20)
    private static let noWidth = CellSize(width: 0, height: 20)
    private static let noHeight = CellSize(width: 10, height: 0)

    static let mappings = [
        // Cells are 1-based; 0, which a terminal shouldn't send, counts
        // as 1.
        Mapping(encoding: .cells, x: 1, y: 1, cell: cell, column: 0, row: 0),
        Mapping(encoding: .cells, x: 0, y: 0, cell: cell, column: 0, row: 0),
        Mapping(encoding: .cells, x: 13, y: 16, cell: cell, column: 12, row: 15),
        // Cells need no cell size.
        Mapping(
            encoding: .cells, x: 13, y: 16, cell: CellSize(width: 0, height: 0), column: 12, row: 15
        ),
        // Pixels are 0-based, divided by the cell's width and height.
        Mapping(encoding: .pixels, x: 0, y: 0, cell: cell, column: 0, row: 0),
        Mapping(encoding: .pixels, x: 9, y: 19, cell: cell, column: 0, row: 0),
        Mapping(encoding: .pixels, x: 10, y: 20, cell: cell, column: 1, row: 1),
        Mapping(encoding: .pixels, x: 123, y: 307, cell: cell, column: 12, row: 15),
        // A cell of no width or no height places no pixel.
        Mapping(encoding: .pixels, x: 123, y: 307, cell: noWidth, column: nil, row: 15),
        Mapping(encoding: .pixels, x: 123, y: 307, cell: noHeight, column: 12, row: nil),
    ]

    // The right half of rows 12 to 23: its corners lie in it, the cells
    // just past each edge don't.
    private static let pane = CellRect(column: 40, row: 12, columns: 40, rows: 12)
    private static let spots = [
        Spot(column: 40, row: 12, lies: true), Spot(column: 79, row: 23, lies: true),
        Spot(column: 60, row: 18, lies: true), Spot(column: 39, row: 12, lies: false),
        Spot(column: 40, row: 11, lies: false), Spot(column: 80, row: 23, lies: false),
        Spot(column: 79, row: 24, lies: false),
    ]

    @Test(
        "a report gives its 0-based screen cell, or none without a cell size", arguments: mappings)
    func mapsCells(_ mapping: Mapping) throws {
        let report = try Self.report(x: mapping.x, y: mapping.y)
        let encoding = mapping.encoding

        let column = PaneMouse.column(atX: mapping.x, encoding: encoding, cell: mapping.cell)
        let row = PaneMouse.row(atY: mapping.y, encoding: encoding, cell: mapping.cell)
        let both = PaneMouse.cell(of: report, encoding: encoding, cell: mapping.cell)

        #expect(column == mapping.column)
        #expect(row == mapping.row)
        if let column, let row {
            #expect(both?.column == column && both?.row == row)
        } else {
            #expect(both == nil)
        }
    }

    @Test("a report lies in a pane from its first cell to its last", arguments: encodings)
    func liesInPane(_ encoding: MouseEncoding) throws {
        for spot in Self.spots {
            let (x, y) = Self.position(column: spot.column, row: spot.row, encoding)
            let report = try Self.report(x: x, y: y)

            #expect(
                PaneMouse.lies(report, in: Self.pane, encoding: encoding, cell: Self.cell)
                    == spot.lies, "\(spot)")
        }
        let anywhere = try Self.report(x: 600, y: 300)
        #expect(!PaneMouse.lies(anywhere, in: Self.pane, encoding: .pixels, cell: Self.noWidth))
    }

    @Test(
        "a click in a lower picker pane picks the line under it, rows counted from the pane's top",
        arguments: encodings)
    func clickInLowerPane(_ encoding: MouseEncoding) async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = Self.lowerPicker(start, encoding)
        let groceries = try Self.wholeTerminalPick(row: 3)

        try await flow.read(Data(Self.click(column: 12, row: 15, encoding).utf8), &state)

        #expect(groceries.window.id == 7)
        #expect(state.panes.pane(Self.two)?.shown?.window == groceries)
        #expect(state.panes.pane(Self.one)?.shown == nil)
        PaneTicksTests.stopTicks(flow, &state)
    }

    @Test("a click or wheel outside the focused pane does nothing", arguments: encodings)
    func outsideDoesNothing(_ encoding: MouseEncoding) async throws {
        let fake = FakeLink([], then: .staysOpen)
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(over: fake, in: terminal)
        var state = Self.lowerPicker(start, encoding)
        let (x, y) = Self.position(column: 12, row: 5, encoding)
        let wheelDown = "\u{1B}[<65;\(x);\(y)M"

        try await flow.read(
            Data((Self.click(column: 12, row: 5, encoding) + wheelDown).utf8), &state)

        for id in [Self.one, Self.two] {
            let picker = try #require(state.panes.pane(id)).picker
            #expect(picker.list.selectedIndex == 0)
        }
        #expect(state.panes.pane(Self.two)?.shown == nil)
        #expect(terminal.written.isEmpty)
        #expect(await LaunchListFlowTests.sent(fake, state).isEmpty)
    }

    // Pin: the forwarder drops a press outside its window's picture, and
    // the ups and drags of a button it never sent down.
    @Test("a press over another pane's picture reaches no window", arguments: encodings)
    func pressOverOtherPicture(_ encoding: MouseEncoding) async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = await Self.twoWindows(start, encoding)
        let mine = try Self.pointing(in: Self.one, encoding, &state)
        let other = try Self.pointing(in: Self.two, encoding, &state)

        // Down over 7's picture, dragged onto 42's, and up there.
        let away =
            "\u{1B}[<0;\(other.x);\(other.y)M\u{1B}[<32;\(mine.x);\(mine.y)M"
            + "\u{1B}[<0;\(mine.x);\(mine.y)m"
        try await flow.read(Data(away.utf8), &state)
        let sentAway = ShowRig.inputs(await LaunchListFlowTests.sent(fake, state))
        // A press over 42's own picture reaches it, so the mouse maps there.
        try await flow.read(Data("\u{1B}[<0;\(mine.x);\(mine.y)M".utf8), &state)
        let sentMine = ShowRig.inputs(await LaunchListFlowTests.sent(fake, state))

        #expect(sentAway.isEmpty)
        guard sentMine.count == 1, case .mouse(let down) = sentMine[0] else {
            Issue.record("sent \(sentMine)")
            return
        }
        #expect(down.windowID == 42)
        #expect(down.action == .down)
        #expect(state.layout.focused == Self.one)
    }

    // Pin: 1.1's clicks; this fails only to compile until PaneMouse exists.
    // A click past the terminal's last column, as a pixel report in its
    // padding is, clicks its row too, as in 1.1.
    @Test("with one pane, clicks are 1.1's", arguments: encodings, [12, 80])
    func onePaneClicks(_ encoding: MouseEncoding, column: Int) async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = Self.reading(start, encoding)
        state.picker = Self.listed
        let groceries = try Self.wholeTerminalPick(row: 3)

        try await flow.read(Data(Self.click(column: column, row: 3, encoding).utf8), &state)

        #expect(state.shown?.window == groceries)
        PaneTicksTests.stopTicks(flow, &state)
    }
}

extension PaneMouseTests {
    // A picker listing `PickerFlowTests.apps`.
    private static var listed: WindowPicker {
        PickerRig.listing(PickerFlowTests.apps)
    }

    // The window a click on screen row `row` picks in a picker listing
    // `PickerFlowTests.apps` over the whole terminal.
    private static func wholeTerminalPick(row: Int) throws -> ResolvedWindow {
        var whole = listed
        let outcome = whole.handle(.click(row: row), terminalRows: PickerRig.fullTerminal.rows)
        guard case .show(let window) = outcome else {
            Issue.record("picked \(outcome)")
            throw PickFailed()
        }
        return window
    }

    // `state` reading mouse reports in `encoding`, with splits on.
    private static func reading(_ state: ShowState, _ encoding: MouseEncoding) -> ShowState {
        var state = state
        state.modes = InputModes(keyboard: .legacy, mouse: encoding)
        state.splits = .on
        state.keys = PickerKeys(modes: state.modes, splits: .on)
        return state
    }

    // `start` split below, read in `encoding`, both pickers listing
    // `PickerFlowTests.apps`, and pane 2 focused.
    private static func lowerPicker(_ start: ShowState, _ encoding: MouseEncoding) -> ShowState {
        var state = PaneRig.split(reading(start, encoding), .below)
        state.picker = listed
        let focused = state.layout.focus(two)
        let acting = state.panes.act(on: two)
        state.picker = listed
        #expect(focused && acting)
        return state
    }

    // `start` split below, read in `encoding`, with pane 1 showing 42 and
    // pane 2 showing 7, each with frame 1 drawn, and pane 1 focused.
    private static func twoWindows(_ start: ShowState, _ encoding: MouseEncoding) async
        -> ShowState
    {
        let state = await PaneRig.showing(
            ShowRig.window, in: one, PaneRig.split(reading(start, encoding), .below),
            frame: Loop.frame(1))
        return await PaneRig.showing(
            PaneRig.notes, in: two, state, frame: Loop.frame(1, windowID: 7))
    }

    // Maps the mouse over pane `pane`'s picture in `encoding`, as drawing
    // its frame does, and gives the report position of the picture's
    // middle cell. The focused pane is current after.
    private static func pointing(
        in pane: PaneID, _ encoding: MouseEncoding, _ state: inout ShowState
    ) throws -> (x: Int, y: Int) {
        _ = state.panes.act(on: pane)
        defer { _ = state.panes.act(on: state.layout.focused) }
        let placement = try #require(state.shown?.sent?.placement)
        let pointer = try #require(
            PointerGeometry(
                placement: placement, cell: state.cell, frameWidth: 16, frameHeight: 10,
                encoding: encoding))
        state.shown?.pointer = pointer
        return position(
            column: placement.column + placement.columns / 2,
            row: placement.row + placement.rows / 2, encoding)
    }

    // A left press and its release on 0-based screen cell `column`, `row`.
    private static func click(column: Int, row: Int, _ encoding: MouseEncoding) -> String {
        let (x, y) = position(column: column, row: row, encoding)
        return "\u{1B}[<0;\(x);\(y)M\u{1B}[<0;\(x);\(y)m"
    }

    // Where a report in `encoding` puts 0-based screen cell `column`,
    // `row`: 1-based cells, or a pixel inside the cell, off its corner.
    private static func position(column: Int, row: Int, _ encoding: MouseEncoding) -> (
        x: Int, y: Int
    ) {
        switch encoding {
        case .cells:
            (column + 1, row + 1)
        case .pixels:
            (column * cell.width + 3, row * cell.height + 7)
        }
    }

    // A left press at `x`, `y`, as a terminal reports it.
    private static func report(x: Int, y: Int) throws -> MouseReport {
        var parser = TerminalInputParser()
        let inputs = parser.feed(Data("\u{1B}[<0;\(x);\(y)M".utf8))
        guard inputs.count == 1, case .mouse(let report) = inputs[0] else {
            Issue.record("parsed \(inputs)")
            throw PickFailed()
        }
        return report
    }

    // A fixture that didn't give what the test needs; recorded already.
    private struct PickFailed: Error {}
}
