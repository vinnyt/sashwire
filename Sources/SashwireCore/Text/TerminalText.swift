/// The one safe way to put text from another app on the terminal.
///
/// Every string that comes from another app (window titles, app names,
/// menu items) goes through `fitted(_:toCells:)` before it is printed.
/// Call sites do not combine `TextSanitizer` and `CellWidth` themselves.
public enum TerminalText {
    /// Returns `untrusted` with controls and bidi characters made inert
    /// (`TextSanitizer.sanitized(_:)`), then cut to at most `limit` cells
    /// (`CellWidth.truncated(_:toCells:)`).
    ///
    /// For example, `fitted("a\u{1B}[2Jb東", toCells: 5)` is `"a[2J…"`.
    public static func fitted(_ untrusted: String, toCells limit: Int) -> String {
        CellWidth.truncated(TextSanitizer.sanitized(untrusted), toCells: limit)
    }

    /// Shown in place of blank text from another app (`isBlank(_:)`), such
    /// as a window without a title.
    public static let untitled = "(untitled)"

    /// Returns whether `untrusted` shows nothing once sanitized: it is
    /// empty, or holds only whitespace and characters that take no cells.
    /// Callers show `untitled` instead, in the CLI and in the menu alike.
    ///
    /// For example, `isBlank("\u{1B}\t\u{200B}")` is true and `isBlank(" a ")`
    /// is false.
    public static func isBlank(_ untrusted: String) -> Bool {
        TextSanitizer.sanitized(untrusted).allSatisfy { character in
            character.isWhitespace || CellWidth.of(character) == 0
        }
    }
}
