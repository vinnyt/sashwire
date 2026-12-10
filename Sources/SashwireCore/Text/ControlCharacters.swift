/// The control characters Sashwire never passes on as a key or as typed
/// text: C0 (U+0000 to U+001F, including ESC), DEL (U+007F) and C1
/// (U+0080 to U+009F, including 8-bit CSI). Each can start or steer an
/// escape sequence. This is the one copy of the rule.
public enum ControlCharacters {
    private static let c0Controls: ClosedRange<Unicode.Scalar> = "\u{00}"..."\u{1F}"

    private static let delete: Unicode.Scalar = "\u{7F}"

    private static let c1Controls: ClosedRange<Unicode.Scalar> = "\u{80}"..."\u{9F}"

    /// Whether `scalar` is a C0 control, DEL or a C1 control.
    public static func contains(_ scalar: Unicode.Scalar) -> Bool {
        c0Controls.contains(scalar) || scalar == delete || c1Controls.contains(scalar)
    }

    /// `text` without its control characters; everything else is kept.
    /// It is not a terminal sanitizer: text printed in a terminal goes
    /// through `TerminalText.fitted(_:toCells:)`.
    ///
    /// For example, `"a\u{7}b\u{9B}c"` becomes `"abc"`.
    public static func removed(from text: String) -> String {
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: text.unicodeScalars.filter { !contains($0) })
        return String(scalars)
    }
}
