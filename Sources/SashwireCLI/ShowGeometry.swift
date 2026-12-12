import SashwireCore

/// The size of one terminal cell, in pixels.
public struct CellSize: Equatable, Sendable {
    /// Width, in pixels.
    public let width: Int

    /// Height, in pixels.
    public let height: Int

    /// A cell `width` × `height` pixels.
    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }
}

/// Where a frame is drawn, in cells: its top-left cell, counted from 0 at
/// the terminal's top-left, and how many columns and rows it covers.
public struct Placement: Equatable, Sendable {
    /// Leftmost column, from 0.
    public let column: Int

    /// Top row, from 0.
    public let row: Int

    /// Width, in cells.
    public let columns: Int

    /// Height, in cells.
    public let rows: Int

    /// A placement `columns` × `rows` cells with its top-left cell at
    /// `column`, `row`.
    public init(column: Int, row: Int, columns: Int, rows: Int) {
        self.column = column
        self.row = row
        self.columns = columns
        self.rows = rows
    }
}

/// Where `sashwire show` draws in a pane (`PaneFrame`): a title row above
/// content that shows the window. Each frame is letterboxed in the
/// content and centred, in whole cells:
///
///     t t t t t t t t   row 0: title
///     . . # # # # . .   rows 1…: content, the frame (#) centred
///     . . # # # # . .
///
/// A session's one pane fills the terminal; its frame comes from the
/// session's layout (`ShowState.paneFrame(in:)`).
public enum ShowGeometry {
    /// One cell's size: `pixelWidth` × `pixelHeight` pixels over
    /// `columns` × `rows` cells, rounded down. They are the terminal's, or
    /// a pane's content's (`PaneFrame.contentPixels` over its `content`).
    /// `nil` when either count is not positive or a side comes to less
    /// than a pixel, as when an SSH terminal reports 0 pixels.
    public static func cellSize(columns: Int, rows: Int, pixelWidth: Int, pixelHeight: Int)
        -> CellSize?
    {
        guard columns > 0, rows > 0 else {
            return nil
        }

        let size = CellSize(width: pixelWidth / columns, height: pixelHeight / rows)
        guard size.width > 0, size.height > 0 else {
            return nil
        }
        return size
    }

    /// `pane`'s content size in pixels, which the window is resized to
    /// match. `nil` when the pane is below `PaneLimits` or its cell size is
    /// unknown (0), or a side has more pixels than `UInt32` holds.
    public static func paneSize(windowID: UInt32, in pane: PaneFrame) -> PaneSize? {
        guard contentCell(of: pane) != nil,
            let width = UInt32(exactly: pane.contentPixels.width),
            let height = UInt32(exactly: pane.contentPixels.height)
        else {
            return nil
        }

        return PaneSize(windowID: windowID, pixelWidth: width, pixelHeight: height)
    }

    /// The cells a `frameWidth` × `frameHeight` pixel frame covers in
    /// `pane`: fitted in its content keeping its aspect ratio, rounded to
    /// whole cells (at least one, at most the content), and centred.
    ///
    /// `nil` when the frame has no pixels on an axis, the pane is below
    /// `PaneLimits`, or its cell size is unknown (0).
    public static func placement(frameWidth: Int, frameHeight: Int, in pane: PaneFrame)
        -> Placement?
    {
        guard frameWidth > 0, frameHeight > 0, let cell = contentCell(of: pane) else {
            return nil
        }

        let box = pane.contentPixels
        let area = Rect(
            origin: Point(x: Double(box.x), y: Double(box.y)),
            size: Size(width: Double(box.width), height: Double(box.height)))
        let picture = CoordinateMapping.letterbox(
            Size(width: Double(frameWidth), height: Double(frameHeight)), in: area)

        let cells = pane.content
        let columns = wholeCells(picture.size.width / Double(cell.width), upTo: cells.columns)
        let rows = wholeCells(picture.size.height / Double(cell.height), upTo: cells.rows)
        return Placement(
            column: cells.column + (cells.columns - columns) / 2,
            row: cells.row + (cells.rows - rows) / 2, columns: columns, rows: rows)
    }

    /// One cell of `pane`'s content: its pixels over its cells, which the
    /// layout makes exact (800 pixels over 80 columns is 10). `nil` when the
    /// pane can't show a window: it is below `PaneLimits`, or its content
    /// has no cells or less than a pixel a cell, as while the terminal's
    /// cell size is unknown (0).
    private static func contentCell(of pane: PaneFrame) -> CellSize? {
        guard pane.isUsable else {
            return nil
        }

        let pixels = pane.contentPixels
        return cellSize(
            columns: pane.content.columns, rows: pane.content.rows, pixelWidth: pixels.width,
            pixelHeight: pixels.height)
    }

    /// `cells` rounded to the nearest whole cell, from 1 to `limit`.
    private static func wholeCells(_ cells: Double, upTo limit: Int) -> Int {
        min(max(Int(cells.rounded()), 1), limit)
    }
}
