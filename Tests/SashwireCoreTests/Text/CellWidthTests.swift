import Testing

@testable import SashwireCore

/// Titles of every shape: ASCII, CJK, emoji, ZWJ families, flags,
/// combining accents, Thai, and a mix.
private let truncationCorpus = [
    "Groceries — Notes",
    "東京タワーの夜景",
    "👍🎉🚀✅",
    "👨‍👩‍👧👨‍👩‍👧",
    "🇯🇵🇫🇷🇩🇪",
    "e\u{301}a\u{300}o\u{308}u\u{302}",
    "น้ำตาลกำลังดี",
    "a東👍🇯🇵e\u{301}☝🏻",
]

// Each pane has a one-line title row, so titles are measured in terminal
// cells and truncated without splitting a grapheme cluster.
@Suite("Cell width")
struct CellWidthTests {
    @Test("ASCII is one cell")
    func ascii() {
        #expect(CellWidth.of("abc") == 3)
    }

    @Test("CJK and Hangul are two cells")
    func cjk() {
        #expect(CellWidth.of("東京한") == 6)
    }

    @Test("emoji presentation is two cells")
    func emoji() {
        #expect(CellWidth.of("👍") == 2)
    }

    @Test("ZWJ family is one two-cell cluster")
    func zwj() {
        #expect(CellWidth.of("👨‍👩‍👧") == 2)
    }

    @Test("flag is two cells")
    func flag() {
        #expect(CellWidth.of("🇯🇵") == 2)
    }

    @Test("text + VS16 is two cells")
    func vs16() {
        #expect(CellWidth.of("❤\u{FE0F}") == 2)
    }

    @Test("combining accent adds nothing")
    func combining() {
        #expect(CellWidth.of("e\u{301}") == 1)
    }

    @Test("fullwidth forms are two cells")
    func fullwidth() {
        #expect(CellWidth.of("Ａ") == 2)
    }

    // One representative per range: vertical forms, ideographic symbols,
    // Tangut, Tangut supplement, kana extensions, enclosed ideographs.
    @Test(
        "more East Asian wide ranges are two cells",
        arguments: ["\u{FE10}", "\u{16FE0}", "\u{17000}", "\u{18D00}", "\u{1B000}", "\u{1F200}"]
    )
    func moreWide(_ text: String) {
        #expect(CellWidth.of(text) == 2)
    }

    // First and last scalar of runs that Unicode 16 and 17 made wide (or
    // added), plus edges of older runs. Pairs read first, last.
    @Test(
        "first and last scalar of each wide run are two cells",
        arguments: [
            "\u{2329}", "\u{232A}",  // angle brackets
            "\u{2630}", "\u{2637}",  // trigrams
            "\u{268A}", "\u{268F}",  // digrams
            "\u{4DC0}", "\u{4DFF}",  // Yijing hexagrams
            "\u{A960}", "\u{A97C}",  // Hangul Jamo extended-A
            "\u{FE50}", "\u{FE6B}",  // small form variants
            "\u{16FF0}", "\u{16FF6}",  // ideographic symbols
            "\u{18D09}", "\u{18D1E}",  // Tangut supplement
            "\u{18D80}", "\u{18DF2}",  // Tangut components supplement
            "\u{1D300}", "\u{1D356}",  // Tai Xuan Jing
            "\u{1D360}", "\u{1D376}",  // counting rods
            "\u{D7A3}",  // last Hangul syllable
            "\u{FE19}",  // last vertical form
        ] as [Unicode.Scalar]
    )
    func wideRunEdges(_ scalar: Unicode.Scalar) {
        #expect(CellWidth.of(Character(scalar)) == 2)
    }

    @Test(
        "the narrow scalar beside a wide run is one cell",
        arguments: [
            "\u{2328}", "\u{232B}",
            "\u{262F}", "\u{2638}",
            "\u{2689}", "\u{2690}",
            "\u{A95F}", "\u{A97D}",
            "\u{FE6C}",
            "\u{16FEF}", "\u{16FF7}",
            "\u{18D1F}",
            "\u{18D7F}", "\u{18DF3}",
            "\u{1D2FF}", "\u{1D357}",
            "\u{1D35F}", "\u{1D377}",
            "\u{D7A4}",
            "\u{303F}",
            "\u{FE1A}",
        ] as [Unicode.Scalar]
    )
    func narrowBesideWideRun(_ scalar: Unicode.Scalar) {
        #expect(CellWidth.of(Character(scalar)) == 1)
    }

    @Test("emoji with a skin-tone modifier is two cells")
    func emojiModifier() {
        #expect(CellWidth.of("☝🏻") == 2)
    }

    // Overcounted on purpose: some terminals draw a modifier base alone
    // in two cells.
    @Test("emoji modifier base alone is two cells")
    func emojiModifierBase() {
        #expect(CellWidth.of("\u{270C}") == 2)
    }

    // SARA AM draws a ring over the letter and a spacing vowel after it.
    @Test("Thai and Lao AM make their cluster two cells")
    func thaiLaoAM() {
        #expect(CellWidth.of("กำ") == 2)
        #expect(CellWidth.of("น้ำ") == 2)
        #expect(CellWidth.of("\u{0E81}\u{0EB3}") == 2)
    }

    // Clusters: น้ำ (2), ต (1), า (1), ล (1).
    @Test("Thai title is measured per cluster")
    func thaiTitle() {
        #expect(CellWidth.of("น้ำตาล") == 5)
    }

    // U+1FAFF is unassigned at Unicode 17; an emoji added there later must
    // not be undercounted by an older runtime.
    @Test("unassigned scalar in the emoji blocks is two cells")
    func unassignedEmoji() {
        #expect(CellWidth.of("\u{1FAFF}") == 2)
    }

    // Soft hyphen is a format character, but terminals draw it.
    @Test("soft hyphen is one cell")
    func softHyphen() {
        #expect(CellWidth.of("a\u{AD}b") == 3)
    }

    @Test("invisible format characters add nothing")
    func formatCharacters() {
        #expect(CellWidth.of("a\u{200B}\u{2060}\u{FEFF}b") == 2)
    }

    // U+0600 is a format character that joins the cluster of the digit
    // after it; the digit still takes a cell.
    @Test("a prepended format character does not hide its base")
    func prependedFormat() {
        #expect(CellWidth.of("\u{0600}1") == 1)
    }

    @Test("text that fits is unchanged")
    func fits() {
        #expect(CellWidth.truncated("Notes", toCells: 5) == "Notes")
    }

    @Test("long text ends with an ellipsis within the limit")
    func ellipsis() {
        #expect(CellWidth.truncated("Groceries", toCells: 5) == "Groc…")
    }

    @Test("a wide character that would cross the limit is dropped whole")
    func wideAtEdge() {
        #expect(CellWidth.truncated("ab東京", toCells: 4) == "ab…")
    }

    @Test("never splits clusters")
    func neverSplitsClusters() {
        #expect(CellWidth.truncated("a👨‍👩‍👧b", toCells: 3) == "a…")
        #expect(CellWidth.truncated("a🇯🇵b", toCells: 3) == "a…")
        #expect(CellWidth.truncated("e\u{301}e\u{301}e\u{301}", toCells: 2) == "e\u{301}…")
    }

    @Test("zero or negative limit gives empty text")
    func zeroLimit() {
        #expect(CellWidth.truncated("abc", toCells: 0).isEmpty)
        #expect(CellWidth.truncated("abc", toCells: -1).isEmpty)
    }

    @Test(
        "truncation fits the limit and keeps the text or a prefix plus ellipsis",
        arguments: truncationCorpus, 0...12
    )
    func truncationProperty(text: String, limit: Int) {
        let result = CellWidth.truncated(text, toCells: limit)

        #expect(CellWidth.of(result) <= limit)
        if limit == 0 {
            #expect(result.isEmpty)
            return
        }
        #expect(result == text || isEllipsizedPrefix(result, of: text))
    }

    @Test("limit of one gives just the ellipsis")
    func one() {
        #expect(CellWidth.truncated("abc", toCells: 1) == "…")
    }

    /// Compared by scalar, so a cluster cut in half would show up.
    private func isEllipsizedPrefix(_ result: String, of text: String) -> Bool {
        let scalars = result.unicodeScalars
        guard scalars.last == CellWidth.ellipsis.unicodeScalars.first else {
            return false
        }
        return text.unicodeScalars.starts(with: scalars.dropLast())
    }
}
