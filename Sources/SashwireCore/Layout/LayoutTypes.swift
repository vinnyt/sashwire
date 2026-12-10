/// Identifies a pane while it is open. The CLI picks the ids; a layout
/// only requires them to be unique.
public struct PaneID: Hashable, Sendable {
    /// The id's number.
    public let rawValue: UInt32

    /// Creates an id from its number.
    public init(_ rawValue: UInt32) {
        self.rawValue = rawValue
    }
}

/// The terminal's size in cells, and one cell's size in pixels.
///
/// A terminal reached over SSH may report a cell size of 0. Layouts still
/// work in cells then; only pixel boxes come out empty.
public struct TerminalSize: Equatable, Sendable {
    /// Width in cells.
    public let columns: Int

    /// Height in cells.
    public let rows: Int

    /// Width of one cell in pixels.
    public let cellWidth: Int

    /// Height of one cell in pixels.
    public let cellHeight: Int

    /// Creates a terminal size.
    public init(columns: Int, rows: Int, cellWidth: Int, cellHeight: Int) {
        self.columns = columns
        self.rows = rows
        self.cellWidth = cellWidth
        self.cellHeight = cellHeight
    }
}

/// A rectangle of terminal cells. `column` and `row` count from 0 at the
/// terminal's top-left cell.
public struct CellRect: Equatable, Sendable {
    /// Leftmost column.
    public let column: Int

    /// Top row.
    public let row: Int

    /// Width in cells.
    public let columns: Int

    /// Height in cells.
    public let rows: Int

    /// Creates a cell rectangle.
    public init(column: Int, row: Int, columns: Int, rows: Int) {
        self.column = column
        self.row = row
        self.columns = columns
        self.rows = rows
    }
}

/// A rectangle in terminal pixels (cells times the cell size), from the
/// terminal's top-left corner.
public struct PixelBox: Equatable, Sendable {
    /// Left edge.
    public let x: Int

    /// Top edge.
    public let y: Int

    /// Width in pixels.
    public let width: Int

    /// Height in pixels.
    public let height: Int

    /// Creates a pixel box.
    public init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

/// Where one pane is drawn: a one-row title above its content.
public struct PaneFrame: Equatable, Sendable {
    /// The pane.
    public let id: PaneID

    /// The title row.
    public let title: CellRect

    /// The cells under the title that show the window.
    public let content: CellRect

    /// `content` in terminal pixels, for placing the window image.
    public let contentPixels: PixelBox

    /// False when the terminal has shrunk the pane below ``PaneLimits``;
    /// the pane is kept but too small to show a window.
    public let isUsable: Bool

    /// Creates a pane frame.
    public init(
        id: PaneID, title: CellRect, content: CellRect, contentPixels: PixelBox, isUsable: Bool
    ) {
        self.id = id
        self.title = title
        self.content = content
        self.contentPixels = contentPixels
        self.isUsable = isUsable
    }
}

/// Where a split puts the new pane.
public enum SplitAxis: Equatable, Sendable {
    /// Right of the focused pane, past a one-column divider.
    case right

    /// Below the focused pane.
    case below
}

/// A direction to move focus in.
public enum Direction: Equatable, Sendable {
    /// Toward the left edge.
    case left

    /// Toward the right edge.
    case right

    /// Toward the top edge.
    case up

    /// Toward the bottom edge.
    case down
}

/// The outcome of splitting the focused pane.
public enum SplitResult: Equatable, Sendable {
    /// Split; the new pane has focus.
    case split

    /// Refused: a half would be smaller than ``PaneLimits``.
    case tooSmall

    /// Refused: the new pane's id is already in the layout.
    case duplicateID
}

/// The outcome of closing the focused pane.
public enum CloseResult: Equatable, Sendable {
    /// Closed; `focus` is the pane that now has focus.
    case closed(focus: PaneID)

    /// Refused: the pane is the only one. The CLI quits instead.
    case lastPane
}

/// The smallest pane a split may create. A terminal resize can still make
/// panes smaller; those report ``PaneFrame/isUsable`` false.
public enum PaneLimits {
    /// Fewest columns.
    public static let minColumns = 10

    /// Fewest rows: the title row and two content rows.
    public static let minRows = 3
}
