/// Makes text from other apps inert before it is printed in a terminal.
///
/// Window titles, app names and menu items come from other, possibly
/// hostile, apps. Control characters in them could start escape sequences
/// that drive the terminal (clear the screen, write the clipboard), and
/// bidi controls could reorder what is shown. Line breaks would split a
/// one-line title row.
enum TextSanitizer {
    /// Line breaks and tabs; each becomes one space so the text stays on
    /// one line.
    private static let lineBreaks: Set<Unicode.Scalar> = [
        "\u{09}",  // tab
        "\u{0A}",  // line feed
        "\u{0D}",  // carriage return
        "\u{2028}",  // line separator
        "\u{2029}",  // paragraph separator
    ]

    private static let space: Unicode.Scalar = " "

    /// Left-to-right and right-to-left marks.
    private static let directionMarks: ClosedRange<Unicode.Scalar> = "\u{200E}"..."\u{200F}"

    private static let arabicLetterMark: ClosedRange<Unicode.Scalar> = "\u{061C}"..."\u{061C}"

    /// Bidi embeddings and overrides: LRE, RLE, PDF, LRO, RLO.
    private static let bidiEmbeddings: ClosedRange<Unicode.Scalar> = "\u{202A}"..."\u{202E}"

    /// Bidi isolates: LRI, RLI, FSI, PDI.
    private static let bidiIsolates: ClosedRange<Unicode.Scalar> = "\u{2066}"..."\u{2069}"

    /// kitty's Unicode image placeholder: kitty draws an image wherever it
    /// is printed.
    private static let imagePlaceholder: ClosedRange<Unicode.Scalar> =
        "\u{10EEEE}"..."\u{10EEEE}"

    /// Scalars dropped outright besides control characters. ZWJ (U+200D)
    /// is not here: emoji sequences need it.
    private static let removed = [
        directionMarks,
        arabicLetterMark,
        bidiEmbeddings,
        bidiIsolates,
        imagePlaceholder,
    ]

    /// Returns `text` with control and bidi characters and kitty's image
    /// placeholder removed, and each line break or tab replaced by one
    /// space. Everything else, including emoji, ZWJ sequences, flags and
    /// CJK, is kept.
    ///
    /// For example, `"a\u{1B}[2J\nb"` becomes `"a[2J b"`.
    static func sanitized(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            // Checked first: tab, LF and CR are also C0 controls.
            if lineBreaks.contains(scalar) {
                scalars.append(space)
                continue
            }
            if isRemoved(scalar) {
                continue
            }
            scalars.append(scalar)
        }
        return String(scalars)
    }

    /// Control characters (C0 with ESC, DEL, C1 with 8-bit CSI), by the
    /// shared rule, and the scalars in `removed`.
    private static func isRemoved(_ scalar: Unicode.Scalar) -> Bool {
        ControlCharacters.contains(scalar) || removed.contains { $0.contains(scalar) }
    }
}
