import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias Rig = PaneMouseRig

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

    private static let noWidth = CellSize(width: 0, height: 20)
    private static let noHeight = CellSize(width: 10, height: 0)

    static let mappings = [
        // Cells are 1-based; 0, which a terminal shouldn't send, counts
        // as 1.
        Mapping(encoding: .cells, x: 1, y: 1, cell: Rig.cell, column: 0, row: 0),
        Mapping(encoding: .cells, x: 0, y: 0, cell: Rig.cell, column: 0, row: 0),
        Mapping(encoding: .cells, x: 13, y: 16, cell: Rig.cell, column: 12, row: 15),
        // Cells need no cell size.
        Mapping(
            encoding: .cells, x: 13, y: 16, cell: CellSize(width: 0, height: 0), column: 12, row: 15
        ),
        // Pixels are 0-based, divided by the cell's width and height.
        Mapping(encoding: .pixels, x: 0, y: 0, cell: Rig.cell, column: 0, row: 0),
        Mapping(encoding: .pixels, x: 9, y: 19, cell: Rig.cell, column: 0, row: 0),
        Mapping(encoding: .pixels, x: 10, y: 20, cell: Rig.cell, column: 1, row: 1),
        Mapping(encoding: .pixels, x: 123, y: 307, cell: Rig.cell, column: 12, row: 15),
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
        let report = try Rig.report(x: mapping.x, y: mapping.y)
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

    @Test("a report lies in a pane from its first cell to its last", arguments: Rig.encodings)
    func liesInPane(_ encoding: MouseEncoding) throws {
        for spot in Self.spots {
            let (x, y) = Rig.position(column: spot.column, row: spot.row, encoding)
            let report = try Rig.report(x: x, y: y)

            #expect(
                PaneMouse.lies(report, in: Self.pane, encoding: encoding, cell: Rig.cell)
                    == spot.lies, "\(spot)")
        }
        let anywhere = try Rig.report(x: 600, y: 300)
        #expect(!PaneMouse.lies(anywhere, in: Self.pane, encoding: .pixels, cell: Self.noWidth))
    }

    @Test(
        "a click in a lower picker pane picks the line under it, rows counted from the pane's top",
        arguments: Rig.encodings)
    func clickInLowerPane(_ encoding: MouseEncoding) async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = Rig.lowerPicker(start, encoding)
        let groceries = try Rig.wholeTerminalPick(row: 3)

        try await flow.read(Data(Rig.click(column: 12, row: 15, encoding).utf8), &state)

        #expect(groceries.window.id == 7)
        #expect(state.panes.pane(Rig.two)?.shown?.window == groceries)
        #expect(state.panes.pane(Rig.one)?.shown == nil)
        PaneTicksTests.stopTicks(flow, &state)
    }

    @Test("a wheel step outside the focused pane does nothing", arguments: Rig.encodings)
    func outsideDoesNothing(_ encoding: MouseEncoding) async throws {
        let fake = FakeLink([], then: .staysOpen)
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(over: fake, in: terminal)
        var state = Rig.lowerPicker(start, encoding)
        let (x, y) = Rig.position(column: 12, row: 5, encoding)

        try await flow.read(Data("\u{1B}[<65;\(x);\(y)M".utf8), &state)

        for id in [Rig.one, Rig.two] {
            let picker = try #require(state.panes.pane(id)).picker
            #expect(picker.list.selectedIndex == 0)
        }
        #expect(state.layout.focused == Rig.two)
        #expect(terminal.written.isEmpty)
        #expect(await LaunchListFlowTests.sent(fake, state).isEmpty)
    }

    // Pin: 1.1's clicks; this fails only to compile until PaneMouse exists.
    // A click past the terminal's last column, as a pixel report in its
    // padding is, clicks its row too, as in 1.1.
    @Test("with one pane, clicks are 1.1's", arguments: Rig.encodings, [12, 80])
    func onePaneClicks(_ encoding: MouseEncoding, column: Int) async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = Rig.reading(start, encoding)
        state.picker = Rig.listed
        let groceries = try Rig.wholeTerminalPick(row: 3)

        try await flow.read(Data(Rig.click(column: column, row: 3, encoding).utf8), &state)

        #expect(state.shown?.window == groceries)
        PaneTicksTests.stopTicks(flow, &state)
    }
}
