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

    // A 3 × 2-cell image `imageID` at (40, 2) whose compressed pixels are
    // `payload`.
    private static func drawing(_ payload: Data, imageID: UInt32 = 32) -> Data {
        let image = KittyImage(
            imageID: imageID, placementID: 1, pixelWidth: 30, pixelHeight: 40, columns: 3,
            rows: 2, payload: payload)
        let cursor = TerminalControl.moveCursor(row: 2, column: 40)
        return Data(cursor.utf8) + KittyGraphics.transmitAndPlace(image)
    }

    // Reads `output`, which must make the reader record an issue whose
    // comment contains `fragment`; any other issue fails the test.
    private static func expectIssue(_ fragment: String, reading output: String) {
        withKnownIssue {
            _ = DrawnCells(output, in: PaneFixtures.terminal)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.contains(fragment) }
        }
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
            TerminalControl.beginUpdate + PickerText.SGR.reverse + PickerText.SGR.reset
            + TerminalControl.endUpdate

        #expect(DrawnCells(output, in: PaneFixtures.terminal).cells.isEmpty)
    }

    // What the session sends that draws nothing: the status and device
    // attributes queries; the Kitty keyboard protocol's query, push and
    // pop; and the private modes it sets and resets: mouse, focus and
    // paste input (with Kitty keys and pixel mouse reports), updates,
    // cursor visibility and autowrap.
    @Test(
        "the session's queries and modes touch no cells",
        arguments: [
            TerminalControl.statusQuery, TerminalControl.deviceAttributesQuery,
            TerminalControl.keyboardQuery, TerminalControl.enableInput(ShowRig.kitty),
            TerminalControl.disableInput(ShowRig.kitty), TerminalControl.beginUpdate,
            TerminalControl.endUpdate, "\u{1B}[?25l\u{1B}[?25h", "\u{1B}[?7l\u{1B}[?7h",
        ])
    func drawsNothing(output: String) {
        #expect(DrawnCells(output, in: PaneFixtures.terminal).cells.isEmpty)
    }

    // xterm's mode 1049 clears the alternate screen as it enters it, and
    // leaving it brings the main screen back: either way every cell
    // changes.
    @Test(
        "switching to or from the alternate screen touches every cell",
        arguments: [
            "\u{1B}[?1049h", "\u{1B}[?1049l", TerminalControl.enterSession,
            TerminalControl.leaveSession,
        ])
    func alternateScreen(output: String) {
        let drawn = DrawnCells(output, in: PaneFixtures.terminal)

        #expect(drawn.cells.count == 80 * 24)
        #expect(drawn.lie(in: CellRect(column: 0, row: 0, columns: 80, rows: 24)))
    }

    // Among them: cursor keys (1), the alternate screens that clear
    // otherwise (47, 1047), any-motion mouse reports (1003), and two
    // modes in one sequence.
    @Test(
        "a mode the session doesn't set is an issue",
        arguments: [
            "\u{1B}[?1h", "\u{1B}[?47h", "\u{1B}[?1047l", "\u{1B}[?1003h", "\u{1B}[?1000;1006h",
            "\u{1B}[4h",
        ])
    func unknownMode(output: String) {
        Self.expectIssue("a mode the reader doesn't know", reading: output)
    }

    // A terminal takes what comes between chunks as part of the image, or
    // drops the image. The last case is another image's first chunk, so
    // the chunk after it is that image's last.
    @Test(
        "output between an image's chunks is an issue",
        arguments: [
            "x", TerminalControl.moveCursor(row: 1, column: 1), TerminalControl.beginUpdate,
            KittyGraphics.deleteAll, KittyGraphics.delete(imageID: 32),
            "\u{1B}_Ga=T,f=24,o=z,s=1,v=1,i=33,p=1,c=1,r=1,C=1,q=2,m=1;AAAA\u{1B}\\",
        ])
    func betweenChunks(output: String) {
        let first = "\u{1B}_Ga=T,f=24,o=z,s=1,v=1,i=32,p=1,c=1,r=1,C=1,q=2,m=1;AAAA\u{1B}\\"
        let last = "\u{1B}_Gm=0,q=2;AAAA\u{1B}\\"

        Self.expectIssue("between an image's chunks", reading: first + output + last)
    }

    // Keys that would put the image elsewhere than `c` × `r` cells at the
    // cursor: a placement relative to another (P, Q, H, V), a virtual one
    // (U), or offsets within the cell (X, Y).
    @Test(
        "an image placed with a key the CLI doesn't send is an issue",
        arguments: ["P", "Q", "H", "V", "U", "X", "Y"])
    func unknownKey(key: String) {
        let keys = "a=T,f=24,o=z,s=1,v=1,i=32,p=1,c=1,r=1,C=1,q=2,m=0,\(key)=1"
        let output = "\u{1B}_G" + keys + ";AAAA\u{1B}\\"

        Self.expectIssue("a key the CLI doesn't send", reading: output)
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

    @Test("live ids: placed and not yet deleted")
    func liveIDs() {
        let placed = Self.drawing(Data([1]), imageID: 32) + Self.drawing(Data([2]), imageID: 33)
        let deleted = placed + Data(KittyGraphics.delete(imageID: 32).utf8)
        let cleared = deleted + Data(KittyGraphics.deleteAll.utf8)

        #expect(DrawnCells(deleted, in: PaneFixtures.terminal).liveIDs == [33])
        #expect(DrawnCells(cleared, in: PaneFixtures.terminal).liveIDs.isEmpty)
    }

    @Test(
        "output the reader doesn't know is an issue",
        arguments: [
            "\n", TerminalControl.cellSizeQuery, "\u{1B}[1K", "\u{1B}[3", "\u{1B}7",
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
