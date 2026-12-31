import SashwireCore

/// Where a mouse report is on the screen, in 0-based cells, and whether it
/// lies in a pane's cells:
///
/// ```
/// cells   x, y from 1 (0 taken as 1) --> column x − 1, row y − 1
/// pixels  x, y from 0                --> column x / width, row y / height
/// ```
///
/// The picker's clicks (`PickerKeys`), the focused pane's hold on the mouse
/// (`ShowFlow.pick(_:_:)`) and the press that moves focus
/// (ShowFlow+InputReads) all map through here, so they agree.
enum PaneMouse {
    /// The 0-based screen row of a report at `y`. Cell reports are
    /// 1-based, and 0, which a terminal shouldn't send, counts as 1; pixel
    /// reports are 0-based, `nil` when the cell has no height.
    static func row(atY y: Int, encoding: MouseEncoding, cell: CellSize) -> Int? {
        index(of: y, encoding: encoding, side: cell.height)
    }

    /// The 0-based screen column of a report at `x`, as `row(atY:)` maps
    /// rows: `nil` for a pixel report when the cell has no width.
    static func column(atX x: Int, encoding: MouseEncoding, cell: CellSize) -> Int? {
        index(of: x, encoding: encoding, side: cell.width)
    }

    /// The 0-based screen cell `report` points at; `nil` when its column
    /// or its row is.
    static func cell(of report: MouseReport, encoding: MouseEncoding, cell: CellSize) -> (
        column: Int, row: Int
    )? {
        guard let column = column(atX: report.x, encoding: encoding, cell: cell),
            let row = row(atY: report.y, encoding: encoding, cell: cell)
        else {
            return nil
        }

        return (column, row)
    }

    /// Whether `report` points at one of `cells`; never when it points at
    /// no cell.
    static func lies(
        _ report: MouseReport, in cells: CellRect, encoding: MouseEncoding, cell: CellSize
    ) -> Bool {
        guard let spot = Self.cell(of: report, encoding: encoding, cell: cell) else {
            return false
        }

        return spans(spot.column, from: cells.column, length: cells.columns)
            && spans(spot.row, from: cells.row, length: cells.rows)
    }

    /// The 0-based cell along one axis of a report at `position`, in cells
    /// `side` pixels long.
    private static func index(of position: Int, encoding: MouseEncoding, side: Int) -> Int? {
        switch encoding {
        case .cells:
            return max(position - 1, 0)
        case .pixels:
            return side > 0 ? position / side : nil
        }
    }

    /// Whether `index` is one of the `length` cells from `start`. Compared
    /// rather than made a range, so a length below 0 holds nothing.
    private static func spans(_ index: Int, from start: Int, length: Int) -> Bool {
        index >= start && index - start < length
    }
}
