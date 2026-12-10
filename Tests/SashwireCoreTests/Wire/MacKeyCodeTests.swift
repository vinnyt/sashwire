import Testing

@testable import SashwireCore

// Key codes on the US ANSI layout: the numbers of the kVK_ constants in
// HIToolbox's Events.h.
@Suite("Mac key codes")
struct MacKeyCodeTests {
    @Test(
        "a lowercase letter is typed on its key without Shift",
        arguments: [("a", 0x00), ("c", 0x08), ("q", 0x0C), ("z", 0x06)]
            as [(Unicode.Scalar, UInt16)]
    )
    func letters(character: Unicode.Scalar, code: UInt16) {
        #expect(MacKeyCode.key(for: character) == MacKey(code: code, level: .base))
    }

    @Test("the Q key's code has a name")
    func ansiQIsQ() {
        #expect(MacKeyCode.ansiQ == 0x0C)
    }

    @Test("an uppercase letter is typed on the same key with Shift")
    func uppercaseIsShifted() {
        #expect(MacKeyCode.key(for: "A") == MacKey(code: 0x00, level: .shifted))
    }

    @Test(
        "punctuation and space are typed on their US keys, with Shift for the upper symbol",
        arguments: [
            ("]", MacKey(code: 0x1E, level: .base)), ("[", MacKey(code: 0x21, level: .base)),
            (";", MacKey(code: 0x29, level: .base)), ("/", MacKey(code: 0x2C, level: .base)),
            ("`", MacKey(code: 0x32, level: .base)), ("!", MacKey(code: 0x12, level: .shifted)),
            ("|", MacKey(code: 0x2A, level: .shifted)), (" ", MacKey(code: 0x31, level: .base)),
            ("~", MacKey(code: 0x32, level: .shifted)), ("?", MacKey(code: 0x2C, level: .shifted)),
        ] as [(Unicode.Scalar, MacKey)]
    )
    func punctuation(character: Unicode.Scalar, key: MacKey) {
        #expect(MacKeyCode.key(for: character) == key)
    }

    @Test(
        "every named key has its key code",
        arguments: [
            (.enter, 0x24), (.tab, 0x30), (.backspace, 0x33), (.escape, 0x35),
            (.delete, 0x75), (.insert, 0x72), (.home, 0x73), (.end, 0x77),
            (.pageUp, 0x74), (.pageDown, 0x79), (.left, 0x7B), (.right, 0x7C),
            (.down, 0x7D), (.up, 0x7E),
        ] as [(NamedKey, UInt16)]
    )
    func named(key: NamedKey, code: UInt16) {
        #expect(MacKeyCode.code(for: key) == code)
    }

    @Test(
        "function keys F1 to F20 have key codes; others have none",
        arguments: [
            (1, 0x7A), (12, 0x6F), (13, 0x69), (20, 0x5A), (21, nil), (0, nil), (.min, nil),
        ] as [(Int, UInt16?)]
    )
    func functionKeys(number: Int, code: UInt16?) {
        #expect(MacKeyCode.code(forFunction: number) == code)
    }

    @Test("a character not on the US layout has no key")
    func nonUSIsNil() {
        #expect(MacKeyCode.key(for: "é") == nil)
    }
}
