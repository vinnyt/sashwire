import SashwireCore

/// The key help that prefix `?` shows over every pane: the keys after the
/// prefix that work now, one line a row from the top.
enum HelpText {
    /// The help's lines with splits off, top to bottom: 1.1's.
    static let lines = lines(.off)

    // The lines before the pane keys' place, after `w`.
    private static let head = [
        "Keys after Ctrl-]",
        "  q        quit",
        "  w        windows",
    ]

    // The pane keys, listed only with splits on: off, they do nothing
    // (`PrefixKeys`).
    private static let paneKeys = [
        "  |        split right",
        "  -        split below",
        "  arrows   move to the pane there",
        "  o        next pane",
        "  x        close the pane",
    ]

    // The lines after the pane keys' place.
    private static let tail = [
        "  ?        this help",
        "  Ctrl-]   send Ctrl-]",
        "  other    send the key with ⌘",
        "Any key closes this.",
    ]

    /// The help's lines, top to bottom, with splits as `splits` says: with
    /// `.on`, the pane keys after `w`.
    static func lines(_ splits: SplitsSwitch) -> [String] {
        switch splits {
        case .off:
            return head + tail
        case .on:
            return head + paneKeys + tail
        }
    }

    /// Clears the screen, then draws each line of the help with splits as
    /// `splits` says on its own row from the top, fitted to `columns`;
    /// lines past `rows` are left out.
    static func screen(columns: Int, rows: Int, splits: SplitsSwitch = .off) -> String {
        let width = max(columns, 0)
        let drawn = lines(splits).prefix(max(rows, 0)).enumerated().map {
            TerminalControl.drawRow($0.offset, TerminalText.fitted($0.element, toCells: width))
        }
        return TerminalControl.clearScreen + drawn.joined()
    }
}
