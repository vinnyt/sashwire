import SashwireCore

/// The cells one pane draws text in; its rows and clears never reach past them.
///
/// A row is drawn in one of two ways. A pane as wide as the terminal
/// erases the whole terminal row, as 1.1 does. A pane beside another
/// blanks only its own cells of the row, then writes over them:
///
///     as wide as the terminal         beside another pane
///     +------------------------+      +----------+-------------+
///     |CUP EL text             |      |  other   |CUP spaces   |
///     +------------------------+      |  pane    |CUP text     |
///                                     +----------+-------------+
///
/// CUP moves the cursor to the row's first cell; EL erases the line.
struct PaneCanvas: Equatable, Sendable {
    /// The pane's cells: its title row and its content.
    let cells: CellRect

    /// The terminal's width in cells. The canvas keeps the terminal's
    /// columns and rows, not its cell size, so two canvases over the same
    /// cells compare equal.
    private let terminalColumns: Int

    /// The terminal's height in cells.
    private let terminalRows: Int

    /// A canvas over `cells` of `terminal`.
    init(cells: CellRect, in terminal: TerminalSize) {
        self.cells = cells
        terminalColumns = terminal.columns
        terminalRows = terminal.rows
    }

    /// A canvas over `frame` in `terminal`: its title row over its content.
    init(_ frame: PaneFrame, in terminal: TerminalSize) {
        let title = frame.title
        let cells = CellRect(
            column: title.column, row: title.row, columns: title.columns,
            rows: title.rows + frame.content.rows)
        self.init(cells: cells, in: terminal)
    }

    /// Width in cells, at least 0.
    var columns: Int {
        max(cells.columns, 0)
    }

    /// Height in cells, at least 0.
    var rows: Int {
        max(cells.rows, 0)
    }

    /// Whether the cells are the whole terminal.
    var fillsTerminal: Bool {
        spansWidth && cells.row == 0 && cells.rows == terminalRows
    }

    /// Whether the cells run from the terminal's left edge to its right.
    private var spansWidth: Bool {
        cells.column == 0 && cells.columns == terminalColumns
    }

    /// Draws `text` on `row`, counted from the pane's top, over whatever
    /// was in the pane's cells of it. `text` is written as is, so the
    /// caller fits it to `columns`: any text from another app went through
    /// `TerminalText.fitted(_:toCells:)`.
    ///
    /// A pane that fills the terminal draws every row as 1.1 does, whatever
    /// the terminal's size, even one of no columns or no rows. A pane that
    /// doesn't fill the terminal draws nothing for a row outside it, or
    /// when it has no columns, and drops the joining characters `text`
    /// starts with (`unjoined(_:)`).
    func row(_ row: Int, _ text: String) -> String {
        if fillsTerminal {
            return TerminalControl.drawRow(cells.row + row, text)
        }
        guard columns > 0, (0..<rows).contains(row) else {
            return ""
        }

        let terminalRow = cells.row + row
        let shown = Self.unjoined(text)
        if spansWidth {
            return TerminalControl.drawRow(terminalRow, shown)
        }

        let start = TerminalControl.moveCursor(row: terminalRow, column: cells.column)
        return start + String(repeating: " ", count: columns) + start + shown
    }

    /// `text` without the joining characters it starts with (`joins(_:)`).
    /// A terminal joins one to the cell left of the cursor, which for a
    /// pane's first cell is a divider's or another pane's, and kitty may
    /// join one at the first column to the last cell of the row above.
    /// `TerminalText.fitted` keeps them; a pane that fills the terminal
    /// draws them as 1.1 does, as every cell they reach is its own.
    ///
    /// Only the start of `text` is looked at. An escape sequence's ESC
    /// joins nothing, so text that starts with one keeps what follows it:
    /// the picker's rows that start with SGR put their marker next.
    ///
    /// For example, `unjoined("\u{301}ab")` is `"ab"`.
    private static func unjoined(_ text: String) -> String {
        String(text.drop(while: joins))
    }

    /// Whether `character` joins the character before it: it extends a
    /// grapheme cluster (a mark, VS16, an emoji modifier, ZWJ), so that
    /// after "a" the two are one character; or it takes no cells, as a
    /// zero-width space does, which extends nothing. `CellWidth` counts
    /// some extenders, such as VS16, as taking cells, so neither test
    /// alone finds them all.
    private static func joins(_ character: Character) -> Bool {
        ("a" + String(character)).count == 1 || CellWidth.of(character) == 0
    }

    /// Blanks the pane: clears the screen when the pane fills the terminal,
    /// as 1.1 does, or else blanks each of its rows.
    var clear: String {
        if fillsTerminal {
            return TerminalControl.clearScreen
        }
        return (0..<rows).map { row($0, "") }.joined()
    }
}
