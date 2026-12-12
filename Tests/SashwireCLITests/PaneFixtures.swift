import SashwireCore

@testable import SashwireCLI

// A terminal of 80 × 24 cells of 10 × 20 pixels, split right: pane 1 on
// the left, a one-column divider at column 39, pane 2 on the right.
enum PaneFixtures {
    static let terminal = TerminalSize(columns: 80, rows: 24, cellWidth: 10, cellHeight: 20)

    // Pane 1: columns 0 to 38.
    static let left = PaneFrame(
        id: PaneID(1), title: CellRect(column: 0, row: 0, columns: 39, rows: 1),
        content: CellRect(column: 0, row: 1, columns: 39, rows: 23),
        contentPixels: PixelBox(x: 0, y: 20, width: 390, height: 460), isUsable: true)

    // Pane 2: columns 40 to 79.
    static let right = PaneFrame(
        id: PaneID(2), title: CellRect(column: 40, row: 0, columns: 40, rows: 1),
        content: CellRect(column: 40, row: 1, columns: 40, rows: 23),
        contentPixels: PixelBox(x: 400, y: 20, width: 400, height: 460), isUsable: true)
}

extension PaneCanvas {
    // A canvas that fills a terminal of `columns` × `rows` cells.
    static func whole(columns: Int, rows: Int) -> PaneCanvas {
        let terminal = TerminalSize(columns: columns, rows: rows, cellWidth: 0, cellHeight: 0)
        return PaneCanvas(
            cells: CellRect(column: 0, row: 0, columns: columns, rows: rows), in: terminal)
    }
}
