import Testing

@testable import SashwireCore

// Every string from another app reaches the terminal through
// TerminalText.fitted, so it must be inert and fit its row.
@Suite("Terminal text")
struct TerminalTextTests {
    /// CSI clear screen, OSC 52 clipboard write, 8-bit CSI, a bidi
    /// override, wide characters and a line break.
    static let hostile =
        "\u{1B}[2J\u{1B}]52;c;ZXZpbA==\u{07}\u{9B}31m\u{202E}東京👨‍👩‍👧🇯🇵 Notes\nmore"

    @Test(
        "hostile text comes out inert and within the limit",
        arguments: [0, 1, 2, 5, 10, 80]
    )
    func hostileFitted(limit: Int) {
        let result = TerminalText.fitted(Self.hostile, toCells: limit)

        #expect(!result.unicodeScalars.contains { $0.properties.generalCategory == .control })
        #expect(!result.unicodeScalars.contains { $0.properties.isBidiControl })
        #expect(CellWidth.of(result) <= limit)
    }

    // Sanitized first: "a[2Jb東" is 7 cells, cut to 5.
    @Test("untrusted text is sanitized, then truncated")
    func sanitizedThenTruncated() {
        #expect(TerminalText.fitted("a\u{1B}[2Jb東", toCells: 5) == "a[2J…")
    }

    // Controls and bidi marks are removed, tabs and line breaks become
    // spaces, and U+200B takes no cells, so none of these shows anything.
    @Test(
        "text that shows nothing once sanitized is blank",
        arguments: ["", "\u{1B}\u{07}", "\t", "   ", "\u{200B}", "\u{202E}\n"]
    )
    func blank(text: String) {
        #expect(TerminalText.isBlank(text))
    }

    @Test(
        "text with anything visible once sanitized isn't blank",
        arguments: ["a", " a ", "\u{1B}[2J", "東", "…"]
    )
    func notBlank(text: String) {
        #expect(!TerminalText.isBlank(text))
    }

    @Test("blank text is shown as (untitled)")
    func untitled() {
        #expect(TerminalText.untitled == "(untitled)")
    }
}
