import Foundation
import SashwireCore
import Testing

@testable import SashwireCLI

// The test reader against the commands the CLI writes, so tests that lean
// on it can trust what it reports.
@Suite("Drawn cells")
struct DrawnCellsTests {
    private typealias Cell = DrawnCells.Cell

    // The cells of a 3 × 2-cell image whose top-left cell is (40, 2).
    private static let imageCells: Set<Cell> = [
        Cell(column: 40, row: 2), Cell(column: 41, row: 2), Cell(column: 42, row: 2),
        Cell(column: 40, row: 3), Cell(column: 41, row: 3), Cell(column: 42, row: 3),
    ]

    // A 3 × 2-cell image at (40, 2) whose compressed pixels are `payload`.
    private static func drawing(_ payload: Data) -> Data {
        let image = KittyImage(
            imageID: 32, placementID: 1, pixelWidth: 30, pixelHeight: 40, columns: 3, rows: 2,
            payload: payload)
        let cursor = TerminalControl.moveCursor(row: 2, column: 40)
        return Data(cursor.utf8) + KittyGraphics.transmitAndPlace(image)
    }

    @Test("an image covers its columns and rows from the cursor")
    func image() {
        let drawn = DrawnCells(Self.drawing(Data([1, 2, 3])), in: PaneFixtures.terminal)

        #expect(drawn.cells == Self.imageCells)
    }

    @Test("an image sent in several chunks covers its cells once")
    func chunkedImage() {
        let payload = Data(repeating: 7, count: KittyGraphics.chunkSize * 2)

        let drawn = DrawnCells(Self.drawing(payload), in: PaneFixtures.terminal)

        #expect(drawn.cells == Self.imageCells)
    }

    @Test("text takes each character's cells and moves the cursor on")
    func text() {
        let output = TerminalControl.moveCursor(row: 1, column: 5) + "a界b"

        let drawn = DrawnCells(output, in: PaneFixtures.terminal)

        let cells = (5...8).map { Cell(column: $0, row: 1) }
        #expect(drawn.cells == Set(cells))
    }

    // A terminal joins a character with no width, such as a lone
    // combining mark, to the cell left of the cursor.
    @Test("a character with no width at a side pane's first cell reaches the cell before it")
    func zeroWidthBeside() {
        let right = PaneCanvas(PaneFixtures.right, in: PaneFixtures.terminal)
        let row = TerminalControl.moveCursor(row: 2, column: 40) + "\u{301}abc"

        #expect(!DrawnCells(row, in: PaneFixtures.terminal).lie(in: right.cells))
    }

    // Joining characters: a combining mark; VS16, an emoji modifier, a
    // spacing mark and Thai SARA AM, which `CellWidth` counts as taking
    // cells; and a zero-width space, which extends nothing but takes none.
    @Test(
        "a joining character changes the cell before the cursor and doesn't move it",
        arguments: ["\u{301}", "\u{FE0F}", "\u{1F3FB}", "\u{0903}", "\u{0E33}", "\u{200B}"])
    func joiner(joiner: String) {
        let output = TerminalControl.moveCursor(row: 2, column: 40) + joiner + "a"

        let drawn = DrawnCells(output, in: PaneFixtures.terminal)

        #expect(drawn.cells == [Cell(column: 39, row: 2), Cell(column: 40, row: 2)])
    }

    // Kitty may join one to the last cell of the row above.
    @Test("a joining character at the first column of a row reaches the row above's last cell")
    func joinerFirstColumn() {
        let output = TerminalControl.moveCursor(row: 3, column: 0) + "\u{301}"

        #expect(DrawnCells(output, in: PaneFixtures.terminal).cells == [Cell(column: 79, row: 2)])
    }

    @Test("a joining character at the terminal's first cell touches nothing")
    func zeroWidthFirstColumn() {
        let output = TerminalControl.moveCursor(row: 0, column: 0) + "\u{301}"

        #expect(DrawnCells(output, in: PaneFixtures.terminal).cells.isEmpty)
    }

    @Test("modes, colours and styles touch no cells")
    func noCells() {
        let output =
            TerminalControl.enterSession + TerminalControl.beginUpdate + PickerText.SGR.reverse
            + PickerText.SGR.reset + TerminalControl.endUpdate

        #expect(DrawnCells(output, in: PaneFixtures.terminal).cells.isEmpty)
    }

    @Test("erasing a line touches the terminal's whole row")
    func eraseLine() {
        let drawn = DrawnCells(TerminalControl.drawRow(3, ""), in: PaneFixtures.terminal)

        #expect(drawn.cells == Set((0..<80).map { Cell(column: $0, row: 3) }))
    }

    @Test("clearing the screen touches every cell")
    func clearScreen() {
        let drawn = DrawnCells(TerminalControl.clearScreen, in: PaneFixtures.terminal)

        #expect(drawn.cells.count == 80 * 24)
        #expect(drawn.lie(in: CellRect(column: 0, row: 0, columns: 80, rows: 24)))
    }

    @Test("deletes by id are listed in order")
    func deletesByID() {
        let output = KittyGraphics.delete(imageID: 33) + KittyGraphics.delete(imageID: 32)

        let drawn = DrawnCells(output, in: PaneFixtures.terminal)

        #expect(drawn.deletedIDs == [33, 32])
        #expect(!drawn.deletesEveryImage)
    }

    @Test("deleting every image is seen")
    func deletesAll() {
        let drawn = DrawnCells(KittyGraphics.deleteAll, in: PaneFixtures.terminal)

        #expect(drawn.deletesEveryImage)
        #expect(drawn.deletedIDs.isEmpty)
    }

    @Test(
        "output the reader doesn't know is an issue",
        arguments: [
            "\n", TerminalControl.statusQuery, "\u{1B}[1K", "\u{1B}[3", "\u{1B}7",
            KittyGraphics.query, "\u{1B}_Ga=d,d=A", "\u{1B}_Gm=0;AAAA\u{1B}\\",
            "\u{1B}_Ga=T,c=3,q=2;AAAA\u{1B}\\",
        ])
    func unknown(output: String) {
        withKnownIssue {
            _ = DrawnCells(output, in: PaneFixtures.terminal)
        }
    }

    @Test("output that isn't UTF-8 is an issue")
    func notUTF8() {
        withKnownIssue {
            _ = DrawnCells(Data([0xFF]), in: PaneFixtures.terminal)
        }
    }
}
