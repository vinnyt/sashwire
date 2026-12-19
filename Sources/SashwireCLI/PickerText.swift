import SashwireCore

/// Draws a picker page as text, one string per screen row:
///
///     0      Sashwire — pick a window          2 apps · 3 windows
///     1      > not▏
///     2        No windows match            (the banner, dim, if any)
///     …      ▸ Notes   Work log            (the lines from `top`)
///     …        Sashwire.app refused the    (a refusal, dim, wrapped in
///              list, then try again.        the rows the lines leave)
///     last   3 more above · ↑↓ move · …    (from 4 rows up)
///
/// The selected line is in reverse video across the width. Every row
/// takes at most the terminal's columns. A line's row doesn't depend on
/// the columns, as the refusal comes after the lines.
enum PickerText {
    /// Most cells the app-name column takes.
    static let appColumnCells = 24

    /// SGR (Select Graphic Rendition, ECMA-48) sequences the picker draws
    /// with.
    enum SGR {
        /// Reverse video, for the selected line.
        static let reverse = "\u{1B}[7m"

        /// Dim text, for the banner and secondary text.
        static let dim = "\u{1B}[2m"

        /// Back to plain text.
        static let reset = "\u{1B}[0m"
    }

    /// Fewest cells between the title and the counts.
    private static let headerGapCells = 2

    private static let prompt = "> "
    private static let cursor = "▏"
    private static let selectedMarker = "▸ "
    private static let unselectedMarker = "  "

    /// Cells between the app-name column and the second column.
    private static let columnGapCells = 2

    /// The footer's count of hidden lines above the screen, for example
    /// `3 more above · `.
    static func hiddenAbove(_ count: Int) -> String {
        "\(count) more above · "
    }

    /// The footer's count of hidden lines below the screen, for example
    /// `5 more below · `.
    static func hiddenBelow(_ count: Int) -> String {
        "\(count) more below · "
    }

    /// How many lines of a page that has lines show on a terminal of
    /// `terminalRows` rows, with or without a `banner` (`RowAllotment`).
    static func listRows(terminalRows: Int, banner: Bool) -> Int {
        // Every page with lines gets the same allotment, so one line stands
        // for any number.
        RowAllotment(rows: terminalRows, banner: banner, rest: .blank, lineCount: 1).listRows
    }

    /// The text of each of the terminal's `rows` rows, with the SGR
    /// sequences in it; blank rows are empty.
    static func rowTexts(_ page: PickerPage, columns: Int, rows: Int) -> [String] {
        let width = max(columns, 0)
        let allotment = RowAllotment(page, rows: rows)
        var texts = [header(page, width: width), filterRow(page.query, width: width)]
        if allotment.showsBanner, let banner = page.banner {
            texts.append(dimRow(banner, width: width))
        }
        texts += listTexts(page, visible: allotment.listRows, width: width)
        if let refusal = page.refusal {
            let lines = wrapped(refusal, cells: width - CellWidth.of(unselectedMarker))
            texts += refusalTexts(lines, rows: allotment.refusalRows, width: width)
        }
        if allotment.showsFooter {
            texts.append(footerRow(page, visible: allotment.listRows, width: width))
        }
        return Array(texts.prefix(max(rows, 0)))
    }

    /// Draws every row of `page` on `canvas`, the pane's, at its size.
    static func screen(_ page: PickerPage, on canvas: PaneCanvas) -> String {
        rowTexts(page, columns: canvas.columns, rows: canvas.rows).enumerated()
            .map { canvas.row($0.offset, $0.element) }
            .joined()
    }

    /// The index in `page.lines` of the line drawn on 0-based screen `row`;
    /// nil for a row that shows no line.
    static func lineIndex(atScreenRow row: Int, page: PickerPage, rows: Int) -> Int? {
        let allotment = RowAllotment(page, rows: rows)
        let offset = row - allotment.firstListRow
        guard offset >= 0, offset < allotment.listRows else {
            return nil
        }

        let index = firstLine(page) + offset
        return index < page.lines.count ? index : nil
    }

    /// `page.top` within the lines.
    private static func firstLine(_ page: PickerPage) -> Int {
        min(max(page.top, 0), page.lines.count)
    }

    /// The notice, its text cut first so its suffix stays; else the title,
    /// with the counts at the right edge when they fit.
    private static func header(_ page: PickerPage, width: Int) -> String {
        if let notice = page.notice {
            var row = RowBuilder(width: width, mark: .unselected)
            row.append(notice.text, upTo: row.free - CellWidth.of(notice.suffix))
            row.append(notice.suffix)
            return row.text
        }

        let title = TerminalText.fitted(page.title, toCells: width)
        let counts = TerminalText.fitted(page.counts, toCells: width)
        let gap = width - CellWidth.of(title) - CellWidth.of(counts)
        guard !counts.isEmpty, gap >= headerGapCells else {
            return title
        }
        return title + String(repeating: " ", count: gap) + counts
    }

    /// `text` as a dim row, indented as an unselected line, fitted.
    private static func dimRow(_ text: String, width: Int) -> String {
        let line = PickerLine(primary: text, secondary: "", style: .dim)
        return lineText(line, column: 0, mark: .unselected, width: width)
    }

    /// `untrusted`, made inert (`TerminalText.fitted`), broken at spaces
    /// into lines of at most `cells` cells. A word wider than that is a
    /// line of its own, cut where it is drawn. Blank text is one empty
    /// line.
    private static func wrapped(_ untrusted: String, cells: Int) -> [String] {
        let words = TerminalText.fitted(untrusted, toCells: .max).split(separator: " ")
        var lines: [String] = []
        var line = ""
        for word in words {
            let joined = line.isEmpty ? String(word) : line + " " + String(word)
            if line.isEmpty || CellWidth.of(joined) <= cells {
                line = joined
                continue
            }

            lines.append(line)
            line = String(word)
        }
        lines.append(line)
        return lines
    }

    /// The refusal's wrapped `lines` as `rows` dim rows. When they don't
    /// all fit, the last row takes the rest, and drawing cuts it with an
    /// ellipsis; blank rows fill what they leave.
    private static func refusalTexts(_ lines: [String], rows: Int, width: Int) -> [String] {
        guard rows > 0 else {
            return []
        }

        var shown = Array(lines.prefix(rows))
        if lines.count > rows {
            shown[rows - 1] = lines[(rows - 1)...].joined(separator: " ")
        }
        let blank = Array(repeating: "", count: rows - shown.count)
        return shown.map { dimRow($0, width: width) } + blank
    }

    /// The prompt, the query and the cursor; the query is cut first.
    private static func filterRow(_ query: String, width: Int) -> String {
        var row = RowBuilder(width: width, mark: .unselected)
        row.append(prompt)
        row.append(query, upTo: row.free - CellWidth.of(cursor))
        row.append(cursor)
        return row.text
    }

    /// The `visible` lines from the first line, then blank rows for the
    /// rest.
    private static func listTexts(_ page: PickerPage, visible: Int, width: Int) -> [String] {
        let column = appColumn(page.lines)
        let first = firstLine(page)
        let shown = min(visible, page.lines.count - first)
        var texts: [String] = []
        for index in first..<first + shown {
            let mark: RowMark = index == page.selected ? .selected : .unselected
            texts.append(lineText(page.lines[index], column: column, mark: mark, width: width))
        }
        return texts + Array(repeating: "", count: visible - shown)
    }

    /// The widest fitted first column among the lines with a second one,
    /// at most `appColumnCells`.
    private static func appColumn(_ lines: [PickerLine]) -> Int {
        lines.filter(\.hasSecondColumn)
            .map { CellWidth.of(TerminalText.fitted($0.primary, toCells: appColumnCells)) }
            .max() ?? 0
    }

    /// The marker, then the first column alone, or padded to `column`
    /// cells and followed by the gap and the second column.
    private static func lineText(
        _ line: PickerLine, column: Int, mark: RowMark, width: Int
    ) -> String {
        var row = RowBuilder(width: width, mark: mark)
        row.append(mark == .selected ? selectedMarker : unselectedMarker)
        let primaryTone: RowTone = line.style == .dim ? .dim : .normal
        if !line.hasSecondColumn {
            row.append(line.primary, tone: primaryTone)
            return row.finished()
        }

        let start = row.used
        row.append(line.primary, upTo: column, tone: primaryTone)
        row.pad(to: start + column + columnGapCells)
        // The title is cut first, so a tag shows whole (see `PlaceText`).
        let layout = PlaceText.layout(
            tag: line.tag, titled: !TerminalText.isBlank(line.secondary), free: row.free)
        row.append(
            line.secondary, upTo: layout.titleCells, tone: line.style == .plain ? .normal : .dim)
        row.pad(to: row.used + layout.gapCells)
        row.append(line.tag, tone: .dim)
        return row.finished()
    }

    /// The hidden-line counts, then the footer.
    private static func footerRow(_ page: PickerPage, visible: Int, width: Int) -> String {
        let above = firstLine(page)
        let below = max(page.lines.count - above - visible, 0)
        var text = ""
        if above > 0 {
            text += hiddenAbove(above)
        }
        if below > 0 {
            text += hiddenBelow(below)
        }
        return TerminalText.fitted(text + page.footer, toCells: width)
    }
}

/// Which rows a page gets on a terminal of `rows` rows. They are given
/// out in this order, while any are left: the header, the filter, one
/// line if the page has any, the banner, the refusal's first row, the
/// footer (from 4 rows up), then more lines. A refusal takes the rows
/// the lines leave. On screen the banner stays above the lines, and the
/// refusal comes after them, so a line's row never depends on how many
/// rows the refusal wraps to:
///
///     rows   two lines and a banner          a line and a refusal
///     3      header, filter, line            header, filter, line
///     4      header, filter, banner, line    + the refusal, cut
///     5      header, filter, banner, line,   + the footer
///            footer
///     6+                                     the refusal gets each new
///                                            row
private struct RowAllotment {
    /// What the rows the lines leave are for.
    enum Rest {
        /// Blank rows under the lines.
        case blank

        /// The refusal, wrapped, then blank rows.
        case refusal
    }

    /// The header and the filter rows.
    private static let topRows = 2

    /// The footer is left out below this many rows.
    private static let footerMinRows = 4

    /// Whether the banner is drawn.
    let showsBanner: Bool

    /// Whether the footer is drawn.
    let showsFooter: Bool

    /// Rows for lines, blank ones under the last line included unless a
    /// refusal takes them.
    let listRows: Int

    /// Rows for the refusal after the lines, blank ones included.
    let refusalRows: Int

    /// The screen row of the first line.
    var firstListRow: Int {
        Self.topRows + (showsBanner ? 1 : 0)
    }

    init(_ page: PickerPage, rows: Int) {
        self.init(
            rows: rows, banner: page.banner != nil,
            rest: page.refusal == nil ? .blank : .refusal, lineCount: page.lines.count)
    }

    init(rows: Int, banner: Bool, rest: Rest, lineCount: Int) {
        var free = max(rows - Self.topRows, 0)
        let firstLine = lineCount > 0 && free > 0 ? 1 : 0
        free -= firstLine
        showsBanner = banner && free > 0
        free -= showsBanner ? 1 : 0
        let firstRefusal = rest == .refusal && free > 0 ? 1 : 0
        free -= firstRefusal
        showsFooter = rows >= Self.footerMinRows && free > 0
        free -= showsFooter ? 1 : 0
        guard firstRefusal > 0 else {
            listRows = firstLine + free
            refusalRows = 0
            return
        }

        let moreLines = min(free, lineCount - firstLine)
        listRows = firstLine + moreLines
        refusalRows = firstRefusal + free - moreLines
    }
}

extension PickerLine {
    /// Whether the second column shows anything (`TerminalText.isBlank`),
    /// or the line has a tag. A line without one shows its first column
    /// alone and doesn't widen the app-name column.
    fileprivate var hasSecondColumn: Bool {
        !TerminalText.isBlank(secondary) || !tag.isEmpty
    }
}

/// Whether a line is the selected one.
private enum RowMark {
    case selected
    case unselected
}

/// How a piece of a row is drawn.
private enum RowTone {
    case normal
    case dim
}

/// Builds one row from left to right, never past `width` cells: each
/// piece is fitted to the cells still free.
private struct RowBuilder {
    let width: Int
    let mark: RowMark
    private(set) var text = ""
    private(set) var used = 0

    /// Cells still free.
    var free: Int {
        max(width - used, 0)
    }

    init(width: Int, mark: RowMark) {
        self.width = width
        self.mark = mark
    }

    /// Appends `untrusted`, fitted to at most `cells` cells and the free
    /// cells. Dim text ends with a reset, so a selected row turns reverse
    /// video back on after it.
    mutating func append(
        _ untrusted: String, upTo cells: Int = .max, tone: RowTone = .normal
    ) {
        let fitted = TerminalText.fitted(untrusted, toCells: min(cells, free))
        if fitted.isEmpty {
            return
        }

        used += CellWidth.of(fitted)
        guard tone == .dim else {
            text += fitted
            return
        }
        let resume = mark == .selected ? PickerText.SGR.reverse : ""
        text += PickerText.SGR.dim + fitted + PickerText.SGR.reset + resume
    }

    /// Appends spaces up to cell `cell`, or the width.
    mutating func pad(to cell: Int) {
        let count = max(min(cell, width) - used, 0)
        text += String(repeating: " ", count: count)
        used += count
    }

    /// The row; a selected one padded to the width in reverse video.
    mutating func finished() -> String {
        guard mark == .selected else {
            return text
        }
        pad(to: width)
        return PickerText.SGR.reverse + text + PickerText.SGR.reset
    }
}
