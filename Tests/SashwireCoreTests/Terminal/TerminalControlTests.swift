import Testing

@testable import SashwireCore

@Suite("Terminal control sequences")
struct TerminalControlTests {
    // Kitty keys with pixel mouse reports, and legacy keys with cell ones.
    private static let kitty = InputModes(keyboard: .kitty, mouse: .pixels)
    private static let legacy = InputModes(keyboard: .legacy, mouse: .cells)

    @Test("entering a session switches to the alternate screen, hides the cursor, stops wrapping")
    func enterExact() {
        #expect(TerminalControl.enterSession == "\u{1B}[?1049h\u{1B}[?25l\u{1B}[?7l")
    }

    @Test("leaving a session deletes every image, then undoes the entry in reverse")
    func leaveExact() {
        #expect(
            TerminalControl.leaveSession
                == "\u{1B}_Ga=d,d=A,q=2\u{1B}\\\u{1B}[?25h\u{1B}[?7h\u{1B}[?1049l")
    }

    // Synchronized output (mode 2026): the terminal shows what comes
    // between the two at once, so a frame's tiles never appear one by one.
    @Test("an update is begun and ended with synchronized output")
    func updateExact() {
        #expect(TerminalControl.beginUpdate == "\u{1B}[?2026h")
        #expect(TerminalControl.endUpdate == "\u{1B}[?2026l")
    }

    @Test("cursor moves take 0-based positions and send 1-based ones")
    func moveCursorOneBased() {
        #expect(TerminalControl.moveCursor(row: 1, column: 3) == "\u{1B}[2;4H")
    }

    @Test("negative cursor positions become 0")
    func moveCursorClampsNegatives() {
        #expect(TerminalControl.moveCursor(row: -1, column: -5) == "\u{1B}[1;1H")
    }

    @Test("the largest position doesn't overflow when made 1-based")
    func moveCursorLargest() {
        #expect(
            TerminalControl.moveCursor(row: .max, column: .max)
                == "\u{1B}[9223372036854775808;9223372036854775808H")
    }

    @Test("clear screen and the two queries are the standard sequences")
    func constants() {
        #expect(TerminalControl.clearScreen == "\u{1B}[2J")
        #expect(TerminalControl.deviceAttributesQuery == "\u{1B}[c")
        #expect(TerminalControl.cellSizeQuery == "\u{1B}[16t")
    }

    @Test("the status query is DSR 5")
    func statusQuery() {
        #expect(TerminalControl.statusQuery == "\u{1B}[5n")
    }

    @Test("Kitty keyboard flags are 31; the keyboard and pixel mouse queries are standard")
    func inputConstants() {
        #expect(TerminalControl.kittyKeyboardFlags == 31)
        #expect(TerminalControl.keyboardQuery == "\u{1B}[?u")
        #expect(TerminalControl.pixelMouseQuery == "\u{1B}[?1016$p")
    }

    @Test("Kitty input pushes flags 31, then turns on mouse, pixels, focus and paste")
    func enableKittyExact() {
        #expect(
            TerminalControl.enableInput(Self.kitty)
                == "\u{1B}[>31u\u{1B}[?1000h\u{1B}[?1002h\u{1B}[?1006h"
                + "\u{1B}[?1016h\u{1B}[?1004h\u{1B}[?2004h")
    }

    @Test("legacy input turns on mouse, focus and paste, without flags or pixels")
    func enableLegacyExact() {
        #expect(
            TerminalControl.enableInput(Self.legacy)
                == "\u{1B}[?1000h\u{1B}[?1002h\u{1B}[?1006h\u{1B}[?1004h\u{1B}[?2004h")
    }

    @Test("turning Kitty input off resets the modes in reverse, then pops the flags")
    func disableKittyExact() {
        #expect(
            TerminalControl.disableInput(Self.kitty)
                == "\u{1B}[?2004l\u{1B}[?1004l\u{1B}[?1016l\u{1B}[?1006l"
                + "\u{1B}[?1002l\u{1B}[?1000l\u{1B}[<u")
    }

    @Test("turning legacy input off resets its modes in reverse")
    func disableLegacyExact() {
        #expect(
            TerminalControl.disableInput(Self.legacy)
                == "\u{1B}[?2004l\u{1B}[?1004l\u{1B}[?1006l\u{1B}[?1002l\u{1B}[?1000l")
    }

    @Test("the keyboard protocol chooses the flags, and the mouse encoding chooses pixels")
    func modesChosenSeparately() {
        let kittyCells = InputModes(keyboard: .kitty, mouse: .cells)
        let legacyPixels = InputModes(keyboard: .legacy, mouse: .pixels)

        #expect(
            TerminalControl.enableInput(kittyCells)
                == "\u{1B}[>31u\u{1B}[?1000h\u{1B}[?1002h\u{1B}[?1006h\u{1B}[?1004h\u{1B}[?2004h")
        #expect(
            TerminalControl.disableInput(kittyCells)
                == "\u{1B}[?2004l\u{1B}[?1004l\u{1B}[?1006l\u{1B}[?1002l\u{1B}[?1000l\u{1B}[<u")
        #expect(
            TerminalControl.enableInput(legacyPixels)
                == "\u{1B}[?1000h\u{1B}[?1002h\u{1B}[?1006h\u{1B}[?1016h\u{1B}[?1004h\u{1B}[?2004h")
        #expect(
            TerminalControl.disableInput(legacyPixels)
                == "\u{1B}[?2004l\u{1B}[?1004l\u{1B}[?1016l\u{1B}[?1006l\u{1B}[?1002l\u{1B}[?1000l")
    }

    @Test("a row is drawn from its first column over a cleared line")
    func drawRowExact() {
        #expect(TerminalControl.drawRow(2, "x") == "\u{1B}[3;1H\u{1B}[2Kx")
    }

    @Test("the title row goes to the top-left of a cleared line")
    func titleRowExact() {
        #expect(
            TerminalControl.titleRow("Safari — GitHub", columns: 80)
                == "\u{1B}[1;1H\u{1B}[2KSafari — GitHub")
    }

    @Test("a hostile title is made inert")
    func hostileTitleInert() {
        #expect(
            TerminalControl.titleRow("x\u{1B}]52;c;ZXZpbA==\u{07}y\u{1B}[2J", columns: 80)
                == "\u{1B}[1;1H\u{1B}[2Kx]52;c;ZXZpbA==y[2J")
    }

    @Test(
        "a long title is cut to the row's width",
        arguments: [
            (5, "\u{1B}[1;1H\u{1B}[2KGroc…"),
            (0, "\u{1B}[1;1H\u{1B}[2K"),
            (-3, "\u{1B}[1;1H\u{1B}[2K"),
        ] as [(Int, String)]
    )
    func titleTruncated(columns: Int, expected: String) {
        #expect(TerminalControl.titleRow("Groceries", columns: columns) == expected)
    }
}
