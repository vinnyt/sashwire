import Testing

@testable import SashwireCore

// The one control-character rule: C0, DEL and C1 never pass as keys or
// typed text.
@Suite("Control characters")
struct ControlCharactersTests {
    @Test(
        "C0, DEL and C1 are control characters; space, NBSP and letters aren't",
        arguments: [
            ("\u{0}", true), ("\u{1F}", true), ("\u{7F}", true), ("\u{80}", true),
            ("\u{9F}", true), (" ", false), ("\u{A0}", false), ("é", false),
        ] as [(Unicode.Scalar, Bool)]
    )
    func contains(scalar: Unicode.Scalar, isControl: Bool) {
        #expect(ControlCharacters.contains(scalar) == isControl)
    }

    @Test("removing control characters keeps the rest of the text")
    func removedFromText() {
        #expect(ControlCharacters.removed(from: "a\u{7}b\u{9B}c") == "abc")
    }
}
