import Foundation
import SashwireCore
import Testing

@testable import SashwireCLI

// The cells some terminal output touches, read the way a terminal would
// from the cursor at (0, 0), so a test can show that a pane's drawing
// stays inside the pane. Image deletes are listed too: they reach images
// wherever those are.
//
// It knows only what the CLI sends: cursor moves (`CSI r;c H`), erase
// line (`CSI 2 K`), clear screen (`CSI 2 J`), the alternate screen
// (`CSI ? 1049 h` and `l`, which touch every cell), SGR, Kitty graphics
// that place (`a=T`) or delete (`a=d,d=I` and `a=d,d=A`) images, and
// printable text; and, touching nothing, the queries, Kitty keyboard
// commands and private modes the session sends, each on an allow-list.
// Anything else is recorded as an issue, so no test passes because the
// reader skipped what it didn't know: an unknown mode, an image key the
// CLI doesn't send, or output between an image's chunks among them.
//
// Positions aren't clamped to the terminal: output aimed past its edge
// shows as cells outside it, which no pane holds.
struct DrawnCells {
    // One terminal cell, from (0, 0) at the top left.
    struct Cell: Hashable {
        let column: Int
        let row: Int
    }

    // Every cell the output wrote or erased.
    let cells: Set<Cell>

    // The ids of images deleted one by one (`a=d,d=I`), in order.
    let deletedIDs: [UInt32]

    // Whether the output deleted every image (`a=d,d=A`).
    let deletesEveryImage: Bool

    // The ids of images placed (`a=T`) and not deleted since: a delete by
    // id (`a=d,d=I`) takes off its one, and deleting every image
    // (`a=d,d=A`) all of them.
    let liveIDs: Set<UInt32>

    // Reads `output` on a terminal of `terminal`'s columns and rows.
    init(_ output: String, in terminal: TerminalSize) {
        var screen = DrawnScreen(terminal: terminal)
        screen.read(output)
        cells = screen.touched
        deletedIDs = screen.deletedIDs
        deletesEveryImage = screen.deletesEveryImage
        liveIDs = screen.liveIDs
    }

    // Reads `output` as UTF-8. Output that isn't is an issue, read as
    // nothing.
    init(_ output: Data, in terminal: TerminalSize) {
        guard let text = String(bytes: output, encoding: .utf8) else {
            Issue.record("the output isn't UTF-8")
            self.init("", in: terminal)
            return
        }
        self.init(text, in: terminal)
    }

    // Whether every touched cell is in `rect`; true when none is.
    func lie(in rect: CellRect) -> Bool {
        let columns = rect.column..<(rect.column + max(rect.columns, 0))
        let rows = rect.row..<(rect.row + max(rect.rows, 0))
        return cells.allSatisfy { columns.contains($0.column) && rows.contains($0.row) }
    }
}
