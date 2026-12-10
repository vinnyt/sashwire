import SashwireCore

/// The key help that prefix `?` shows over the pane: the keys after the
/// prefix that work now, one line a row from the top.
enum HelpText {
    /// The help's lines, top to bottom.
    static let lines = [
        "Keys after Ctrl-]",
        "  q        quit",
        "  w        windows",
        "  ?        this help",
        "  Ctrl-]   send Ctrl-]",
        "  other    send the key with ⌘",
        "Any key closes this.",
    ]

    /// Clears the screen, then draws each line on its own row from the
    /// top, fitted to `columns`; lines past `rows` are left out.
    static func screen(columns: Int, rows: Int) -> String {
        let width = max(columns, 0)
        let drawn = lines.prefix(max(rows, 0)).enumerated().map {
            TerminalControl.drawRow($0.offset, TerminalText.fitted($0.element, toCells: width))
        }
        return TerminalControl.clearScreen + drawn.joined()
    }
}
