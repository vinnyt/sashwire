import SashwireCore

/// The text `sashwire list` prints: one line per window, with the window
/// id, app name and title separated by tabs, for example
/// `42\tSafari\tGitHub\n`.
///
/// App names and titles come from other apps, so they go through
/// `TerminalText.fitted(_:toCells:)`. That also turns their tabs and line
/// breaks into spaces, so every window stays one line of three fields. A
/// blank title (`TerminalText.isBlank(_:)`) prints as
/// `TerminalText.untitled`.
public enum ListText {
    /// Most cells an app name takes.
    public static let appCells = 40

    /// Most cells a window title takes.
    public static let titleCells = 80

    private static let fieldSeparator = "\t"
    private static let lineEnd = "\n"

    /// Returns the lines for every window of `apps`, in order. No apps or
    /// no windows give empty text.
    public static func render(_ apps: [AppEntry]) -> String {
        var text = ""
        for app in apps {
            let name = TerminalText.fitted(app.name, toCells: appCells)
            for window in app.windows {
                let fields = ["\(window.id)", name, title(of: window)]
                text += fields.joined(separator: fieldSeparator) + lineEnd
            }
        }
        return text
    }

    private static func title(of window: WindowEntry) -> String {
        if TerminalText.isBlank(window.title) {
            return TerminalText.untitled
        }

        return TerminalText.fitted(window.title, toCells: titleCells)
    }
}
