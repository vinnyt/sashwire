import SashwireCore
import Testing

@testable import SashwireCLI

@Suite("Pane canvas")
struct PaneCanvasTests {
    // Pane 2 of the fixtures: the right half, title row included.
    private let right = PaneCanvas(PaneFixtures.right, in: PaneFixtures.terminal)

    // Every cell of `rect`.
    private static func everyCell(of rect: CellRect) -> Set<DrawnCells.Cell> {
        let columns = rect.column..<(rect.column + rect.columns)
        let rows = rect.row..<(rect.row + rect.rows)
        return Set(rows.flatMap { row in columns.map { DrawnCells.Cell(column: $0, row: row) } })
    }

    @Test("the fixtures are PaneLayout's right split of 80 × 24")
    func fixtures() {
        var layout = PaneLayout(pane: PaneID(1))
        let split = layout.split(.right, newPane: PaneID(2), in: PaneFixtures.terminal)

        #expect(split == .split)
        #expect(
            layout.frames(in: PaneFixtures.terminal) == [PaneFixtures.left, PaneFixtures.right])
    }

    // The row has no text, so only the erase can reach the right pane.
    @Test("the reader sees an erased line reach past a pane")
    func readerCatchesEraseLine() {
        let drawn = DrawnCells(TerminalControl.drawRow(0, ""), in: PaneFixtures.terminal)

        #expect(!drawn.lie(in: right.cells))
    }

    @Test("a pane filling the terminal draws rows and clears as 1.1 does")
    func wholeIsOnePointOne() {
        let canvas = PaneCanvas.whole(columns: 80, rows: 24)

        #expect(canvas.fillsTerminal)
        #expect(canvas.row(0, "Safari") == TerminalControl.drawRow(0, "Safari"))
        #expect(canvas.row(23, "x") == TerminalControl.drawRow(23, "x"))
        #expect(canvas.clear == TerminalControl.clearScreen)
    }

    // 1.1 draws a row in a terminal of no columns or no rows too, as before
    // the terminal is measured.
    @Test(
        "a pane filling a terminal with no cells draws rows as 1.1 does",
        arguments: [(0, 0), (80, 0), (0, 24)])
    func wholeWithNoCells(columns: Int, rows: Int) {
        let canvas = PaneCanvas.whole(columns: columns, rows: rows)

        #expect(canvas.row(0, "x") == TerminalControl.drawRow(0, "x"))
    }

    @Test("a row beside another pane blanks the pane's cells of it, then draws the text")
    func rowBeside() {
        let row = right.row(2, "abc")

        let cursor = TerminalControl.moveCursor(row: 2, column: 40)
        #expect(row == cursor + String(repeating: " ", count: 40) + cursor + "abc")
        #expect(DrawnCells(row, in: PaneFixtures.terminal).lie(in: right.cells))
    }

    // A terminal joins a character that extends the one before it, or
    // takes no cells, to the cell left of the cursor: at the pane's first
    // cell, one outside the pane. VS16, the emoji modifier and the
    // spacing mark take cells by `CellWidth`'s count.
    @Test(
        "a row beside another pane drops only the joining characters it starts with",
        arguments: [
            ("\u{301}\u{200B}abc", "abc"),
            ("\u{FE0F}東", "東"),
            ("\u{1F3FB}ab", "ab"),
            ("\u{0903}ab", "ab"),
            ("a\u{301}bc", "a\u{301}bc"),
            ("\u{1B}[7m▸ a\u{1B}[0m", "\u{1B}[7m▸ a\u{1B}[0m"),
            ("\u{301}", ""),
        ])
    func leadingJoiners(text: String, drawn: String) {
        let cursor = TerminalControl.moveCursor(row: 0, column: 40)

        #expect(right.row(0, text) == cursor + String(repeating: " ", count: 40) + cursor + drawn)
    }

    // Kitty may join a character at the first column to the row above.
    @Test("a full-width pane below another drops the joining characters a row starts with")
    func fullWidthBelowJoiner() {
        let below = PaneCanvas(
            cells: CellRect(column: 0, row: 12, columns: 80, rows: 12), in: PaneFixtures.terminal)

        #expect(below.row(0, "\u{301}x") == TerminalControl.drawRow(12, "x"))
    }

    @Test("a pane filling the terminal draws a row's joining start as 1.1 does")
    func wholeKeepsJoiners() {
        let canvas = PaneCanvas.whole(columns: 80, rows: 24)

        #expect(canvas.row(0, "\u{301}abc") == TerminalControl.drawRow(0, "\u{301}abc"))
    }

    @Test("clearing a pane beside another blanks exactly its cells")
    func clearBeside() {
        let drawn = DrawnCells(right.clear, in: PaneFixtures.terminal)

        #expect(drawn.cells == Self.everyCell(of: right.cells))
        #expect(!right.clear.contains(TerminalControl.clearScreen))
    }

    @Test("a full-width pane below another erases whole rows, which are its own")
    func fullWidthBelow() {
        let below = PaneCanvas(
            cells: CellRect(column: 0, row: 12, columns: 80, rows: 12), in: PaneFixtures.terminal)

        #expect(!below.fillsTerminal)
        #expect(below.row(0, "x") == TerminalControl.drawRow(12, "x"))
        #expect(DrawnCells(below.clear, in: PaneFixtures.terminal).lie(in: below.cells))
    }

    @Test("a row outside the pane draws nothing", arguments: [-1, 24])
    func rowOutside(row: Int) {
        #expect(right.row(row, "x").isEmpty)
    }

    // Review Focus 2.
    @Test("a pane with no cells draws nothing")
    func noCells() {
        let empty = PaneCanvas(
            cells: CellRect(column: 80, row: 0, columns: 0, rows: 24), in: PaneFixtures.terminal)

        #expect(empty.row(0, "x").isEmpty)
        #expect(empty.clear.isEmpty)
    }
}
