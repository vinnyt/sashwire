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

/// Where `sashwire show` draws: one pane filling the terminal, a title row
/// above content that shows the window. Each frame is letterboxed in the
/// content and centred, in whole cells:
///
///     t t t t t t t t   row 0: title
///     . . # # # # . .   rows 1…: content, the frame (#) centred
///     . . # # # # . .
public enum ShowGeometry {
    /// The pane `show` draws in, the only one in its layout.
    private static let paneID = PaneID(1)

    /// One cell's size: the terminal's pixels over its cells, rounded
    /// down. `nil` when either count is not positive or a side comes to
    /// less than a pixel, as when an SSH terminal reports 0 pixels.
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

    /// The content's size in pixels, which the window is resized to match.
    /// `nil` when the terminal is below `PaneLimits` or its cell size is
    /// unknown (0), or a side has more pixels than `UInt32` holds.
    public static func paneSize(windowID: UInt32, terminal: TerminalSize) -> PaneSize? {
        guard let pixels = usablePane(in: terminal)?.contentPixels,
            let width = UInt32(exactly: pixels.width),
            let height = UInt32(exactly: pixels.height)
        else {
            return nil
        }

        return PaneSize(windowID: windowID, pixelWidth: width, pixelHeight: height)
    }

    /// The cells a `frameWidth` × `frameHeight` pixel frame covers: fitted
    /// in the content keeping its aspect ratio, rounded to whole cells (at
    /// least one, at most the content), and centred.
    ///
    /// `nil` when the frame has no pixels on an axis, the terminal is below
    /// `PaneLimits`, or its cell size is unknown (0).
    public static func placement(frameWidth: Int, frameHeight: Int, terminal: TerminalSize)
        -> Placement?
    {
        guard frameWidth > 0, frameHeight > 0, let pane = usablePane(in: terminal) else {
            return nil
        }

        let box = pane.contentPixels
        let area = Rect(
            origin: Point(x: Double(box.x), y: Double(box.y)),
            size: Size(width: Double(box.width), height: Double(box.height)))
        let picture = CoordinateMapping.letterbox(
            Size(width: Double(frameWidth), height: Double(frameHeight)), in: area)

        // `usablePane(in:)` checked the pixels are positive, so the cell
        // sides are too.
        let cells = pane.content
        let columns = wholeCells(
            picture.size.width / Double(terminal.cellWidth), upTo: cells.columns)
        let rows = wholeCells(picture.size.height / Double(terminal.cellHeight), upTo: cells.rows)
        return Placement(
            column: cells.column + (cells.columns - columns) / 2,
            row: cells.row + (cells.rows - rows) / 2, columns: columns, rows: rows)
    }

    /// Where the pane is drawn in `terminal`, or `nil` when it can't show a
    /// window: it is below `PaneLimits`, or the cell size is unknown so its
    /// content has no pixels.
    private static func usablePane(in terminal: TerminalSize) -> PaneFrame? {
        guard let pane = PaneLayout(pane: paneID).frames(in: terminal).first, pane.isUsable,
            pane.contentPixels.width > 0, pane.contentPixels.height > 0
        else {
            return nil
        }
        return pane
    }

    /// `cells` rounded to the nearest whole cell, from 1 to `limit`.
    private static func wholeCells(_ cells: Double, upTo limit: Int) -> Int {
        min(max(Int(cells.rounded()), 1), limit)
    }
}
