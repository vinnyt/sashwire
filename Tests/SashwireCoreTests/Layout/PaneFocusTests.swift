import Testing

@testable import SashwireCore

/// A click on a cell, and the pane expected under it (nil for none).
struct Click: Sendable {
    let column: Int
    let row: Int
    let pane: PaneID?
}

/// A focus move in two panes split along `axis` on the standard terminal,
/// then shrunk to `size`: from pane `start` toward `direction`, landing on
/// pane `end`.
struct EmptyPaneMove: Sendable {
    let axis: SplitAxis
    let size: TerminalSize
    let start: UInt32
    let direction: Direction
    let end: UInt32
}

/// 80 x 1: of two stacked panes, the upper one has no rows.
private let oneRow = TerminalSize(columns: 80, rows: 1, cellWidth: 10, cellHeight: 20)

/// 80 x 0: two stacked panes both have no rows, at the same row.
private let noRows = TerminalSize(columns: 80, rows: 0, cellWidth: 10, cellHeight: 20)

/// 0 x 24: two side-by-side panes and their divider have no columns, at
/// the same column.
private let noColumns = TerminalSize(columns: 0, rows: 24, cellWidth: 10, cellHeight: 20)

@Suite("Pane focus")
struct PaneFocusTests {
    @Test("moving focus by direction reaches the neighbour on that side")
    func focusByDirection() {
        var layout = twoByTwo()
        #expect(layout.focus(PaneID(1)) == true)
        let walk: [(Direction, UInt32)] = [
            (.right, 2), (.down, 4), (.left, 3), (.up, 1),
            (.down, 3), (.right, 4), (.up, 2), (.left, 1),
        ]

        for (direction, expected) in walk {
            layout.moveFocus(direction, in: standardTerminal)
            #expect(layout.focused == PaneID(expected), "moving \(direction)")
        }
    }

    @Test(
        "moving focus past the edge of the terminal keeps focus",
        arguments: zip(
            [UInt32(1), 1, 2, 2, 3, 3, 4, 4],
            [Direction.left, .up, .right, .up, .left, .down, .right, .down]
        )
    )
    func focusStaysAtEdge(pane: UInt32, direction: Direction) {
        var layout = twoByTwo()
        #expect(layout.focus(PaneID(pane)) == true)

        layout.moveFocus(direction, in: standardTerminal)

        #expect(layout.focused == PaneID(pane))
    }

    @Test(
        "moving focus picks the neighbour sharing the most border, the topmost on a tie",
        arguments: zip([25, 24], [UInt32(3), 2])
    )
    func focusPrefersMostOverlap(rows: Int, expected: UInt32) {
        // 1 | (2 over 3): on 25 rows pane 2 gets 12 rows and pane 3 gets 13.
        let size = TerminalSize(columns: 80, rows: rows, cellWidth: 10, cellHeight: 20)
        var layout = PaneLayout(pane: PaneID(1))
        #expect(layout.split(.right, newPane: PaneID(2), in: size) == .split)
        #expect(layout.split(.below, newPane: PaneID(3), in: size) == .split)
        #expect(layout.focus(PaneID(1)) == true)

        layout.moveFocus(.right, in: size)

        #expect(layout.focused == PaneID(expected))
    }

    @Test("moving focus stops at the nearest pane, not one further along")
    func focusStopsAtNearest() {
        // 1 | ((2 over 3) | 4): pane 4 shares more border with 1 but is
        // further away.
        var nested = PaneLayout(pane: PaneID(1))
        #expect(nested.split(.right, newPane: PaneID(2), in: standardTerminal) == .split)
        #expect(nested.split(.right, newPane: PaneID(4), in: standardTerminal) == .split)
        #expect(nested.focus(PaneID(2)) == true)
        #expect(nested.split(.below, newPane: PaneID(3), in: standardTerminal) == .split)
        #expect(nested.focus(PaneID(1)) == true)
        var across = threeAcross()
        #expect(across.focus(PaneID(2)) == true)

        nested.moveFocus(.right, in: standardTerminal)
        across.moveFocus(.left, in: standardTerminal)

        #expect(nested.focused == PaneID(2))
        #expect(across.focused == PaneID(3))
    }

    @Test("focusing the next pane follows reading order and wraps around")
    func focusNextCycles() {
        var layout = threeAcross()
        #expect(layout.focus(PaneID(1)) == true)
        var visited: [PaneID] = []

        for _ in 0..<4 {
            layout.focusNext()
            visited.append(layout.focused)
        }

        #expect(visited == [PaneID(3), PaneID(2), PaneID(1), PaneID(3)])
    }

    @Test(
        "a click finds the pane whose title or content holds the cell, else none",
        arguments: [
            Click(column: 0, row: 0, pane: PaneID(1)),
            Click(column: 38, row: 23, pane: PaneID(1)),
            Click(column: 40, row: 0, pane: PaneID(2)),
            Click(column: 79, row: 23, pane: PaneID(2)),
            Click(column: 39, row: 0, pane: nil),
            Click(column: 39, row: 12, pane: nil),
            Click(column: 80, row: 5, pane: nil),
            Click(column: 5, row: 24, pane: nil),
            Click(column: -1, row: 5, pane: nil),
            Click(column: 5, row: -1, pane: nil),
        ]
    )
    func focusByClick(click: Click) {
        var layout = PaneLayout(pane: PaneID(1))
        #expect(layout.split(.right, newPane: PaneID(2), in: standardTerminal) == .split)

        let pane = layout.pane(atColumn: click.column, row: click.row, in: standardTerminal)

        #expect(pane == click.pane)
    }

    @Test(
        "moving focus follows the splits even when panes have no rows or columns",
        arguments: [
            EmptyPaneMove(axis: .below, size: oneRow, start: 1, direction: .down, end: 2),
            EmptyPaneMove(axis: .below, size: oneRow, start: 2, direction: .up, end: 1),
            EmptyPaneMove(axis: .below, size: noRows, start: 1, direction: .down, end: 2),
            EmptyPaneMove(axis: .below, size: noRows, start: 1, direction: .up, end: 1),
            EmptyPaneMove(axis: .below, size: noRows, start: 2, direction: .down, end: 2),
            EmptyPaneMove(axis: .right, size: noColumns, start: 1, direction: .right, end: 2),
            EmptyPaneMove(axis: .right, size: noColumns, start: 2, direction: .left, end: 1),
            EmptyPaneMove(axis: .right, size: noColumns, start: 1, direction: .left, end: 1),
            EmptyPaneMove(axis: .right, size: noColumns, start: 2, direction: .right, end: 2),
        ]
    )
    func focusAcrossEmptyPanes(move: EmptyPaneMove) {
        var layout = PaneLayout(pane: PaneID(1))
        #expect(layout.split(move.axis, newPane: PaneID(2), in: standardTerminal) == .split)
        #expect(layout.focus(PaneID(move.start)) == true)

        layout.moveFocus(move.direction, in: move.size)

        #expect(layout.focused == PaneID(move.end))
    }

    @Test("focusing a pane that is not in the layout is refused")
    func focusUnknownPane() {
        var layout = PaneLayout(pane: PaneID(1))

        #expect(layout.focus(PaneID(99)) == false)
        #expect(layout.focused == PaneID(1))
    }
}
