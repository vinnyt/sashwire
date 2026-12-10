/// Measures text in terminal cells and truncates it to fit a row.
///
/// Each pane has a one-line title row a fixed number of cells wide. The
/// model is kitty's text sizing protocol ("algorithm for splitting text
/// into cells") at Unicode 17: text splits into grapheme clusters
/// (UAX #29, Swift's `Character`), so a flag, a ZWJ family or a letter
/// with its accent is never split; a cluster's width comes from its first
/// visible scalar (East Asian Wide or Fullwidth, or emoji presentation, is
/// two cells; marks and invisible format characters are none); VS16 makes
/// it two cells.
///
/// Overcounting is safe: a title is cut a little early. Undercounting
/// overflows the row. So every doubtful case counts two cells.
///
/// Text that ends in a prepended format character such as U+0600 joins
/// the next character printed, so renderers must position each title
/// absolutely.
///
/// Text from other apps goes through `TerminalText.fitted(_:toCells:)`,
/// which sanitizes before measuring.
public enum CellWidth {
    /// Appended to truncated text. Takes one cell.
    public static let ellipsis: Character = "…"

    private static let zeroCells = 0
    private static let narrowCells = 1
    private static let wideCells = 2

    /// Variation selector 16: asks for emoji presentation, which is wide.
    private static let emojiSelector: Unicode.Scalar = "\u{FE0F}"

    /// Skin-tone modifiers; an emoji they modify is wide.
    private static let emojiModifiers: ClosedRange<Unicode.Scalar> = "\u{1F3FB}"..."\u{1F3FF}"

    /// Thai SARA AM and Lao AM: a ring over the letter before them plus a
    /// spacing vowel, so their cluster takes two cells.
    private static let amVowels: Set<Unicode.Scalar> = ["\u{0E33}", "\u{0EB3}"]

    /// A pair of regional indicators is a flag.
    private static let regionalIndicators: ClosedRange<Unicode.Scalar> =
        "\u{1F1E6}"..."\u{1F1FF}"

    /// Emoji blocks. A scalar here that this runtime does not know is
    /// probably a newer emoji, so it counts wide.
    private static let emojiBlocks: ClosedRange<Unicode.Scalar> = "\u{1F000}"..."\u{1FAFF}"

    /// Categories that draw nothing of their own: combining marks, and
    /// format characters such as ZWJ, U+200B and U+FEFF.
    private static let zeroWidthCategories: Set<Unicode.GeneralCategory> = [
        .nonspacingMark,
        .enclosingMark,
        .format,
    ]

    /// A format character that terminals draw anyway, in one cell.
    private static let softHyphen: Unicode.Scalar = "\u{AD}"

    /// Returns how many terminal cells `character` takes: 0, 1 or 2.
    public static func of(_ character: Character) -> Int {
        let scalars = character.unicodeScalars
        if scalars.contains(where: widensCluster) {
            return wideCells
        }
        // The base is the first scalar that draws something. It is usually
        // the first scalar, but a prepended format character such as U+0600
        // can join the cluster ahead of it.
        guard let base = scalars.first(where: { !isZeroWidth($0) }) else {
            return zeroCells
        }
        return isWide(base) ? wideCells : narrowCells
    }

    /// Returns how many terminal cells `text` takes.
    public static func of(_ text: String) -> Int {
        text.reduce(0) { $0 + of($1) }
    }

    /// Returns `text` cut to at most `limit` cells. Text that fits is
    /// returned unchanged. Otherwise whole characters are kept and
    /// `ellipsis` is appended, so no cluster is split. A limit of zero or
    /// less gives empty text.
    ///
    /// For example, `truncated("Groceries", toCells: 5)` is `"Groc…"`.
    static func truncated(_ text: String, toCells limit: Int) -> String {
        guard limit > 0 else {
            return ""
        }
        if of(text) <= limit {
            return text
        }

        let budget = limit - of(ellipsis)
        var kept = ""
        var used = 0
        for character in text {
            let width = of(character)
            if used + width > budget {
                break
            }
            kept.append(character)
            used += width
        }
        kept.append(ellipsis)
        return kept
    }

    private static func isZeroWidth(_ scalar: Unicode.Scalar) -> Bool {
        scalar != softHyphen
            && zeroWidthCategories.contains(scalar.properties.generalCategory)
    }

    /// Scalars that make their whole cluster wide wherever they appear in it.
    private static func widensCluster(_ scalar: Unicode.Scalar) -> Bool {
        scalar == emojiSelector || emojiModifiers.contains(scalar) || amVowels.contains(scalar)
    }

    /// Whether a cluster's base scalar is wide.
    private static func isWide(_ scalar: Unicode.Scalar) -> Bool {
        let properties = scalar.properties
        return properties.isEmojiPresentation
            || properties.isEmojiModifierBase
            || regionalIndicators.contains(scalar)
            || isUnknownEmoji(scalar)
            || WideRanges.all.contains { $0.contains(scalar.value) }
    }

    private static func isUnknownEmoji(_ scalar: Unicode.Scalar) -> Bool {
        emojiBlocks.contains(scalar) && scalar.properties.generalCategory == .unassigned
    }
}
