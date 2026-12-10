/// Panes tiled by splitting the terminal, tmux-style, and the pane with
/// focus.
///
/// The layout is a tree of even splits and stores no sizes: every
/// rectangle is worked out from the terminal size passed in, so after a
/// resize the CLI asks for ``frames(in:)`` again. Each pane is a title row
/// above its content, and side-by-side panes have a one-column divider
/// between them. Panes 1 | (2 over 3) on a 9 x 6 terminal, with `t` for
/// title cells, `.` for content and `|` for the divider:
///
///     t t t t | t t t t
///     . . . . | . . . .
///     . . . . | . . . .
///     . . . . | t t t t
///     . . . . | . . . .
///     . . . . | . . . .
public struct PaneLayout: Equatable, Sendable {
    /// A split tree: a pane, or a split of its rectangle between two
    /// subtrees.
    private indirect enum Node: Equatable, Sendable {
        case pane(PaneID)
        case split(Split)

        /// The panes in reading order: depth-first, first subtree first.
        var panes: [PaneID] {
            switch self {
            case .pane(let id):
                return [id]
            case .split(let split):
                return split.first.panes + split.second.panes
            }
        }

        /// The first pane in reading order.
        var firstPane: PaneID {
            switch self {
            case .pane(let id):
                return id
            case .split(let split):
                return split.first.firstPane
            }
        }

        /// This tree with the leaf for `pane` replaced by `node`.
        func replacing(_ pane: PaneID, with node: Self) -> Self {
            switch self {
            case .pane(let id):
                return id == pane ? node : self
            case .split(let split):
                let first = split.first.replacing(pane, with: node)
                let second = split.second.replacing(pane, with: node)
                return .split(Split(split.axis, first, second))
            }
        }

        /// This tree without the leaf for `pane`. Its sibling subtree, the
        /// heir, takes their parent's place. Nil when `pane` is the whole
        /// tree or not in it.
        func removing(_ pane: PaneID) -> (tree: Self, heir: Self)? {
            guard case .split(let split) = self else { return nil }
            if split.first == .pane(pane) {
                return (split.second, split.second)
            }
            if split.second == .pane(pane) {
                return (split.first, split.first)
            }
            if let removal = split.first.removing(pane) {
                return (.split(Split(split.axis, removal.tree, split.second)), removal.heir)
            }
            guard let removal = split.second.removing(pane) else { return nil }
            return (.split(Split(split.axis, split.first, removal.tree)), removal.heir)
        }

        /// The panes a move toward `direction` meets first on entering this
        /// subtree: those along the edge it crosses.
        func entered(_ direction: Direction) -> [PaneID] {
            guard case .split(let split) = self else { return panes }
            if direction == split.axis.forward {
                return split.first.entered(direction)
            }
            if direction == split.axis.backward {
                return split.second.entered(direction)
            }
            return split.first.entered(direction) + split.second.entered(direction)
        }

        /// The panes just across the nearest split that a move from `pane`
        /// toward `direction` crosses. Empty at the terminal's edge; nil
        /// when `pane` is not in this tree.
        func neighbours(of pane: PaneID, toThe direction: Direction) -> [PaneID]? {
            guard case .split(let split) = self else { return self == .pane(pane) ? [] : nil }
            if let inner = split.first.neighbours(of: pane, toThe: direction) {
                let crosses = inner.isEmpty && direction == split.axis.forward
                return crosses ? split.second.entered(direction) : inner
            }
            guard let inner = split.second.neighbours(of: pane, toThe: direction) else {
                return nil
            }
            let crosses = inner.isEmpty && direction == split.axis.backward
            return crosses ? split.first.entered(direction) : inner
        }
    }

    /// A split's axis and its two subtrees, the first left of or above the
    /// second. (One associated value keeps `case .split(let split)` patterns
    /// acceptable to both swift-format and SwiftLint.)
    private struct Split: Equatable, Sendable {
        let axis: SplitAxis
        let first: Node
        let second: Node

        init(_ axis: SplitAxis, _ first: Node, _ second: Node) {
            self.axis = axis
            self.first = first
            self.second = second
        }
    }

    private var root: Node

    /// The pane that keys go to. Splits and closes act on it. Always one of
    /// ``panes``.
    public private(set) var focused: PaneID

    /// Creates a layout of one pane, which has focus.
    public init(pane: PaneID) {
        root = .pane(pane)
        focused = pane
    }

    /// The panes in reading order: depth-first, the left or upper side of
    /// each split first.
    public var panes: [PaneID] {
        root.panes
    }

    /// Splits the focused pane in two, putting `newPane` right of or below
    /// it, and focuses `newPane`.
    ///
    /// Leaves the layout unchanged when `newPane` is already in it, or when
    /// either half would be smaller than ``PaneLimits`` in `terminal`.
    public mutating func split(
        _ axis: SplitAxis, newPane: PaneID, in terminal: TerminalSize
    ) -> SplitResult {
        guard !panes.contains(newPane) else {
            return .duplicateID
        }
        let halves = tiling(in: terminal).rect(of: focused).map { Halves(of: $0, axis) }
        guard let halves, halves.first.fitsPane, halves.second.fitsPane else {
            return .tooSmall
        }

        root = root.replacing(focused, with: .split(Split(axis, .pane(focused), .pane(newPane))))
        focused = newPane
        return .split
    }

    /// Closes the focused pane. Its sibling subtree takes its space, and the
    /// first pane of that subtree, in reading order, takes focus.
    ///
    /// The only pane is never closed: the result is ``CloseResult/lastPane``.
    public mutating func closeFocused() -> CloseResult {
        guard let removal = root.removing(focused) else {
            return .lastPane
        }

        root = removal.tree
        focused = removal.heir.firstPane
        return .closed(focus: focused)
    }

    /// Moves focus to the pane bordering the focused one on `direction`'s
    /// side. Of several, the one sharing the most border wins, then the
    /// topmost or leftmost. At the terminal's edge, focus stays.
    ///
    /// The bordering panes come from the split tree, so a move goes the
    /// right way even when shrunken panes have no rows or columns and
    /// geometry alone cannot tell which side they are on.
    public mutating func moveFocus(_ direction: Direction, in terminal: TerminalSize) {
        let tiling = tiling(in: terminal)
        let neighbours = root.neighbours(of: focused, toThe: direction) ?? []
        guard let current = tiling.rect(of: focused) else { return }

        let best = tiling.tiles.filter { neighbours.contains($0.id) }.max {
            Self.rank($0.rect, from: current, direction)
                < Self.rank($1.rect, from: current, direction)
        }
        if let best {
            focused = best.id
        }
    }

    /// Moves focus to the next pane in reading order, wrapping to the first.
    public mutating func focusNext() {
        let order = panes
        guard let index = order.firstIndex(of: focused) else { return }
        focused = order[(index + 1) % order.count]
    }

    /// Focuses `pane`. Returns false, changing nothing, when it is not in
    /// the layout.
    public mutating func focus(_ pane: PaneID) -> Bool {
        guard panes.contains(pane) else {
            return false
        }

        focused = pane
        return true
    }

    /// The pane whose title or content holds the cell, or nil for a divider
    /// cell or a cell outside the terminal.
    public func pane(atColumn column: Int, row: Int, in terminal: TerminalSize) -> PaneID? {
        tiling(in: terminal).tiles.first { $0.rect.contains(column: column, row: row) }?.id
    }

    /// Where each pane is drawn in `terminal`, in reading order.
    ///
    /// Negative sizes count as zero, so no rectangle has a negative size. A
    /// rectangle with no cells may start just past the terminal's edge;
    /// draw nothing for it.
    public func frames(in terminal: TerminalSize) -> [PaneFrame] {
        let cellWidth = max(0, terminal.cellWidth)
        let cellHeight = max(0, terminal.cellHeight)
        return tiling(in: terminal).tiles.map {
            Self.frame(of: $0, cellWidth: cellWidth, cellHeight: cellHeight)
        }
    }

    /// The one-column dividers between side-by-side panes in `terminal`.
    ///
    /// A divider with no cells may start just past the terminal's edge;
    /// draw nothing for it.
    public func dividers(in terminal: TerminalSize) -> [CellRect] {
        tiling(in: terminal).dividers
    }

    /// The tree laid out in `terminal`.
    private func tiling(in terminal: TerminalSize) -> Tiling {
        var tiling = Tiling()
        Self.tile(root, in: Self.whole(terminal), into: &tiling)
        return tiling
    }

    /// Lays out `node` in `rect`, adding its panes and dividers to `tiling`.
    private static func tile(_ node: Node, in rect: CellRect, into tiling: inout Tiling) {
        switch node {
        case .pane(let id):
            tiling.tiles.append(Tile(id: id, rect: rect))
        case .split(let split):
            let halves = Halves(of: rect, split.axis)
            if let divider = halves.divider {
                tiling.dividers.append(divider)
            }
            tile(split.first, in: halves.first, into: &tiling)
            tile(split.second, in: halves.second, into: &tiling)
        }
    }

    /// A pane's title row over its content, which fills the rest of the
    /// tile; a tile with no rows has no title row either.
    private static func frame(of tile: Tile, cellWidth: Int, cellHeight: Int) -> PaneFrame {
        let rect = tile.rect
        let titleRows = min(Chrome.titleRows, rect.rows)
        let title = CellRect(
            column: rect.column, row: rect.row, columns: rect.columns, rows: titleRows)
        let content = CellRect(
            column: rect.column, row: rect.row + titleRows, columns: rect.columns,
            rows: rect.rows - titleRows)
        let pixels = PixelBox(
            x: content.column * cellWidth, y: content.row * cellHeight,
            width: content.columns * cellWidth, height: content.rows * cellHeight)

        return PaneFrame(
            id: tile.id, title: title, content: content, contentPixels: pixels,
            isUsable: rect.fitsPane)
    }

    /// How good `rect` is as a focus target from `current`, higher first:
    /// cells of border shared, then nearness to the top or left edge.
    private static func rank(
        _ rect: CellRect, from current: CellRect, _ direction: Direction
    ) -> (Int, Int) {
        let across = direction.isHorizontal ? rect.rowSpan : rect.columnSpan
        let currentAcross = direction.isHorizontal ? current.rowSpan : current.columnSpan
        return (across.clamped(to: currentAcross).count, -across.lowerBound)
    }

    /// The whole terminal as a cell rectangle, negative sizes counted as 0.
    private static func whole(_ terminal: TerminalSize) -> CellRect {
        CellRect(column: 0, row: 0, columns: max(0, terminal.columns), rows: max(0, terminal.rows))
    }
}

/// Fixed sizes of what the layout draws around window images.
private enum Chrome {
    /// Rows of the title above each pane's content.
    static let titleRows = 1

    /// Columns of the divider between side-by-side panes.
    static let dividerColumns = 1
}

/// A pane and the rectangle it fills, title and content.
private struct Tile {
    let id: PaneID
    let rect: CellRect
}

/// The panes and dividers of a laid-out tree.
private struct Tiling {
    /// Each pane's whole rectangle, title and content, in reading order.
    var tiles: [Tile] = []

    /// The dividers between side-by-side panes.
    var dividers: [CellRect] = []

    /// The rectangle of `pane`, or nil when it is not in the layout.
    func rect(of pane: PaneID) -> CellRect? {
        tiles.first { $0.id == pane }?.rect
    }
}

/// A rectangle split evenly in two; the first half gets the smaller share
/// of an odd size. Side-by-side halves have a divider between them, which
/// shrinks to fit a rectangle narrower than it.
private struct Halves {
    let first: CellRect
    let divider: CellRect?
    let second: CellRect

    init(of rect: CellRect, _ axis: SplitAxis) {
        switch axis {
        case .right:
            let dividerWidth = min(Chrome.dividerColumns, rect.columns)
            let available = rect.columns - dividerWidth
            let firstWidth = available / 2
            first = CellRect(
                column: rect.column, row: rect.row, columns: firstWidth, rows: rect.rows)
            divider = CellRect(
                column: rect.column + firstWidth, row: rect.row, columns: dividerWidth,
                rows: rect.rows)
            second = CellRect(
                column: rect.column + firstWidth + dividerWidth, row: rect.row,
                columns: available - firstWidth, rows: rect.rows)
        case .below:
            let firstHeight = rect.rows / 2
            first = CellRect(
                column: rect.column, row: rect.row, columns: rect.columns, rows: firstHeight)
            divider = nil
            second = CellRect(
                column: rect.column, row: rect.row + firstHeight, columns: rect.columns,
                rows: rect.rows - firstHeight)
        }
    }
}

extension SplitAxis {
    /// The move that crosses such a split from its first subtree to its
    /// second.
    fileprivate var forward: Direction {
        self == .right ? .right : .down
    }

    /// The move that crosses such a split from its second subtree to its
    /// first.
    fileprivate var backward: Direction {
        self == .right ? .left : .up
    }
}

extension Direction {
    /// Whether the move is left or right.
    fileprivate var isHorizontal: Bool {
        self == .left || self == .right
    }
}

extension CellRect {
    /// The columns the rectangle covers.
    fileprivate var columnSpan: Range<Int> {
        column..<(column + columns)
    }

    /// The rows the rectangle covers.
    fileprivate var rowSpan: Range<Int> {
        row..<(row + rows)
    }

    /// Whether a pane this size is at least ``PaneLimits``.
    fileprivate var fitsPane: Bool {
        columns >= PaneLimits.minColumns && rows >= PaneLimits.minRows
    }

    /// Whether the rectangle holds the cell.
    fileprivate func contains(column: Int, row: Int) -> Bool {
        columnSpan.contains(column) && rowSpan.contains(row)
    }
}
