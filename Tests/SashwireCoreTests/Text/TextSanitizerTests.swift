import Testing

@testable import SashwireCore

// Window titles, app names and menu items come from other, possibly
// hostile, apps and are printed in the terminal's title rows.
@Suite("Text sanitizer")
struct TextSanitizerTests {
    @Test("plain text is unchanged")
    func plainUnchanged() {
        #expect(TextSanitizer.sanitized("Safari — GitHub") == "Safari — GitHub")
    }

    @Test("CSI escape sequence is made inert")
    func csiInert() {
        #expect(TextSanitizer.sanitized("a\u{1B}[2Jb") == "a[2Jb")
    }

    @Test("OSC 52 clipboard write is made inert")
    func osc52Inert() {
        let hostile = "x\u{1B}]52;c;ZXZpbA==\u{07}y"
        #expect(TextSanitizer.sanitized(hostile) == "x]52;c;ZXZpbA==y")
    }

    @Test("C1 controls including 8-bit CSI are removed")
    func c1Removed() {
        #expect(TextSanitizer.sanitized("a\u{9B}31mb\u{85}c\u{9D}d") == "a31mbcd")
    }

    @Test("NUL, BEL, BS and DEL are removed")
    func c0Removed() {
        #expect(TextSanitizer.sanitized("a\u{0}b\u{7}c\u{8}d\u{7F}e") == "abcde")
    }

    @Test("bidi overrides, isolates and marks are removed")
    func bidiRemoved() {
        let text =
            "a\u{202E}b\u{202A}\u{202B}\u{202C}\u{202D}c"
            + "\u{2066}\u{2067}\u{2068}\u{2069}d\u{200E}\u{200F}\u{061C}e"
        #expect(TextSanitizer.sanitized(text) == "abcde")
    }

    // kitty draws an image wherever this scalar is printed.
    @Test("kitty image placeholder is removed")
    func imagePlaceholderRemoved() {
        #expect(TextSanitizer.sanitized("a\u{10EEEE}b") == "ab")
    }

    @Test("line breaks and tabs become one space each")
    func lineBreaksBecomeSpaces() {
        #expect(TextSanitizer.sanitized("a\nb\rc\td\u{2028}e\u{2029}f") == "a b c d e f")
    }

    @Test("no control or bidi scalar survives, over every Unicode scalar")
    func everyScalar() {
        var every = String.UnicodeScalarView()
        for value in UInt32(0)...0x10FFFF {
            // Surrogates are not scalars, so they give nil.
            if let scalar = Unicode.Scalar(value) {
                every.append(scalar)
            }
        }

        let result = TextSanitizer.sanitized(String(every)).unicodeScalars

        #expect(!result.contains { $0.properties.generalCategory == .control })
        #expect(!result.contains { $0.properties.isBidiControl })
    }

    @Test("emoji, ZWJ sequences, flags and CJK survive")
    func wideTextSurvives() {
        let text = "家族 👨‍👩‍👧 🇯🇵 é 東京"
        #expect(TextSanitizer.sanitized(text) == text)
    }
}
