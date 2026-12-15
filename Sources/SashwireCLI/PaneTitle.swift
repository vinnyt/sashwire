import SashwireCore

/// How a pane's title row shows whether the pane has focus.
enum TitleMark: Equatable, Sendable {
    /// One pane: no mark, the row 1.1 draws. (Not `none`, which
    /// SwiftLint's `discouraged_none_name` keeps for `Optional`.)
    case unmarked

    /// The focused pane, beside others: ● ends the row.
    case focused

    /// A pane beside the focused one: the row is dimmed, without ●.
    case unfocused
}

/// A pane's title row with its mark (`TitleMark`): a window's, or the
/// first row of a picker's page. Beside other panes the text is cut to
/// the columns less ●'s 2 cells, marked or not, so ● always shows and a
/// title doesn't shift when focus moves:
///
///     focused      Safari — GitH…  +2 windows ●
///     unfocused    Safari — GitH…  +2 windows      (dim)
///
/// The dim goes around the drawn row, outside the text: the text still
/// starts with the title, so `PaneCanvas` drops the joining characters it
/// starts with, and the SGR survives the canvas's cursor moves.
enum PaneTitle {
    /// The row's text for `mark` at `columns`, with no SGR of its own:
    /// `text`, which fits what it gives to the cells it is asked for, at
    /// `columns`, or at `columns` less ●'s cells, then ● when focused. ●
    /// is cut too in a pane narrower than it.
    static func row(_ text: (Int) -> String, mark: TitleMark, columns: Int) -> String {
        let cells = textCells(columns: columns, mark: mark)
        switch mark {
        case .unmarked:
            return text(columns)
        case .focused:
            return text(cells) + TerminalText.fitted(PaneText.mark, toCells: columns)
        case .unfocused:
            return text(cells)
        }
    }

    /// The cells the row's text takes at `columns` with `mark`: all of
    /// them in one pane; else the columns less ●'s cells, marked or not,
    /// none in a pane narrower than ●. The same-window question's header
    /// is sized by it too (`SameWindowQuestion.notice(cells:)`).
    static func textCells(columns: Int, mark: TitleMark) -> Int {
        guard mark != .unmarked else {
            return columns
        }

        return max(columns - CellWidth.of(PaneText.mark), 0)
    }

    /// `row`, the text `row(_:mark:columns:)` gave, drawn on the first row
    /// of `canvas`; dimmed when unfocused.
    static func drawn(_ row: String, mark: TitleMark, on canvas: PaneCanvas) -> String {
        guard mark == .unfocused else {
            return canvas.row(0, row)
        }

        return PickerText.SGR.dim + canvas.row(0, row) + PickerText.SGR.reset
    }

    /// Draws every row of `page` on `canvas`, as `PickerText.screen` does,
    /// its first row, the header, marked as a window's title row is.
    static func pickerScreen(_ page: PickerPage, on canvas: PaneCanvas, mark: TitleMark)
        -> String
    {
        guard mark != .unmarked else {
            return PickerText.screen(page, on: canvas)
        }

        let header = row(
            { PickerText.rowTexts(page, columns: $0, rows: 1).first ?? "" }, mark: mark,
            columns: canvas.columns)
        let rest = PickerText.rowTexts(page, columns: canvas.columns, rows: canvas.rows)
            .enumerated().dropFirst()
            .map { canvas.row($0.offset, $0.element) }
        return drawn(header, mark: mark, on: canvas) + rest.joined()
    }
}
