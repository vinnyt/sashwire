import SashwireCore

/// The shown window's title row: its title, then, once the app it belongs
/// to has more windows than when the show started, how many more and how
/// to pick one.
///
///     Safari — GitHub  +2 windows, prefix w
///
/// The hint stays whole however long the title: the title is cut first.
enum WindowTitle {
    /// What follows the title of a window that takes no input.
    static let viewOnly = "  view only"

    /// `  +1 window, prefix w`, `  +2 windows, prefix w`: what follows the
    /// title when the shown app has `extra` windows more; empty for none.
    static func hint(_ extra: Int) -> String {
        guard extra > 0 else {
            return ""
        }

        let noun = extra == 1 ? "window" : "windows"
        return "  +\(extra) \(noun), prefix w"
    }

    /// The title row's text: `title`, which comes from another app, fitted
    /// to `columns` less the cells of what follows it, then `viewOnly`
    /// while `control` is denied and the hint for `extra`; the whole row
    /// cut to `columns`, so one wider than the row is cut too.
    static func row(
        _ title: String, extra: Int, control: Permission = .granted, columns: Int
    ) -> String {
        let mark = control == .denied ? viewOnly : ""
        return row(title, suffix: mark + hint(extra), columns: columns)
    }

    /// `title`, which comes from another app, fitted to `columns` less the
    /// cells of `suffix`, the CLI's own words, then `suffix`; the whole
    /// row cut to `columns`.
    static func row(_ title: String, suffix: String, columns: Int) -> String {
        let width = max(columns, 0)
        let titleCells = max(width - CellWidth.of(suffix), 0)
        return TerminalText.fitted(
            TerminalText.fitted(title, toCells: titleCells) + suffix, toCells: width)
    }
}
