/// Control sequences the CLI writes to the terminal while it shows a
/// window (ECMA-48 and xterm private modes).
public enum TerminalControl {
    /// Switches to the alternate screen, hides the cursor and turns
    /// autowrap off, so drawing never scrolls the screen.
    public static let enterSession =
        privateMode(.alternateScreen, .set) + privateMode(.cursorVisible, .reset)
        + privateMode(.autowrap, .reset)

    /// Clears the whole screen. The cursor doesn't move.
    public static let clearScreen = csi + "2J"

    /// Asks for the primary device attributes (DA1). Every terminal
    /// answers, so the answer marks the end of earlier replies.
    public static let deviceAttributesQuery = csi + "c"

    /// Asks for the terminal's status (DSR 5); the reply is `CSI 0 n`. Its
    /// round trip shows how long the way back to the terminal takes.
    public static let statusQuery = csi + "5n"

    /// Asks for the size of one cell in pixels; the reply is
    /// `CSI 6 ; height ; width t`.
    public static let cellSizeQuery = csi + "16t"

    /// The Kitty keyboard flags a show pushes: disambiguate (1), event
    /// types (2), alternate keys (4), all keys as escape codes (8) and
    /// associated text (16).
    public static let kittyKeyboardFlags = 31

    /// Asks for the Kitty keyboard flags in force. Only a terminal that
    /// speaks the protocol answers, with `CSI ? flags u`.
    public static let keyboardQuery = csi + "?u"

    /// Asks for the setting of SGR-pixel mouse mode 1016 (DECRQM). The
    /// reply is `CSI ? 1016 ; setting $ y`.
    public static let pixelMouseQuery = csi + "?\(PrivateMode.pixelMouse.rawValue)$p"

    /// Control Sequence Introducer.
    private static let csi = "\u{1B}["

    /// Erases the cursor's line. The cursor doesn't move.
    private static let eraseLine = csi + "2K"

    /// Pushes `kittyKeyboardFlags` onto the Kitty keyboard stack.
    private static let pushKeyboardFlags = csi + ">\(kittyKeyboardFlags)u"

    /// Pops one entry off the Kitty keyboard stack, restoring the flags in
    /// force before the push.
    private static let popKeyboardFlags = csi + "<u"

    /// xterm private modes (DEC private mode numbers).
    private enum PrivateMode: Int {
        /// DECTCEM: show the cursor.
        case cursorVisible = 25

        /// DECAWM: wrap at the right margin.
        case autowrap = 7

        /// The alternate screen, saving the cursor on entry and restoring it
        /// on exit.
        case alternateScreen = 1049

        /// Mouse button presses and releases.
        case mouseButtons = 1000

        /// Mouse motion while a button is held.
        case mouseDrags = 1002

        /// Focus in and out reports.
        case focusEvents = 1004

        /// SGR mouse reports, `CSI < … M` and `CSI < … m`.
        case sgrMouse = 1006

        /// SGR mouse reports in pixels rather than cells.
        case pixelMouse = 1016

        /// Pasted text between `CSI 200 ~` and `CSI 201 ~`.
        case bracketedPaste = 2004

        /// Synchronized output: what comes while it is set is shown at
        /// once when it is reset.
        case synchronizedOutput = 2026
    }

    /// The final byte that sets (DECSET) or resets (DECRST) a private mode.
    private enum ModeChange: String {
        case set = "h"
        case reset = "l"
    }

    /// Deletes every image and its data, then undoes `enterSession` in
    /// reverse: shows the cursor, turns autowrap back on and leaves the
    /// alternate screen.
    public static let leaveSession =
        KittyGraphics.deleteAll + privateMode(.cursorVisible, .set)
        + privateMode(.autowrap, .set) + privateMode(.alternateScreen, .reset)

    /// Begins an update the terminal shows all at once, when `endUpdate`
    /// comes (synchronized output). Terminals without it ignore both.
    public static let beginUpdate = privateMode(.synchronizedOutput, .set)

    /// Ends the update `beginUpdate` began, showing it.
    public static let endUpdate = privateMode(.synchronizedOutput, .reset)

    /// Turns on what a show reads, after `enterSession`: pushes the Kitty
    /// keyboard flags when `modes` use Kitty keys, then turns on mouse
    /// presses, releases and drags as SGR reports, in pixels when `modes`
    /// say so, focus reports and bracketed paste.
    public static func enableInput(_ modes: InputModes) -> String {
        let push = modes.keyboard == .kitty ? pushKeyboardFlags : ""
        return push + inputModes(modes).map { privateMode($0, .set) }.joined()
    }

    /// Undoes `enableInput(modes)` in reverse, before `leaveSession`: resets
    /// the modes, then pops the Kitty keyboard flags if they were pushed.
    public static func disableInput(_ modes: InputModes) -> String {
        let pop = modes.keyboard == .kitty ? popKeyboardFlags : ""
        return inputModes(modes).reversed().map { privateMode($0, .reset) }.joined() + pop
    }

    /// Moves the cursor to 0-based `row` and `column`, sent as 1-based CUP.
    /// Negative values count as 0.
    public static func moveCursor(row: Int, column: Int) -> String {
        csi + "\(oneBased(row));\(oneBased(column))H"
    }

    /// Draws `text` on 0-based `row` from its first column, over whatever
    /// was there. `text` is written as is, so it must already be fitted to
    /// the row: any text from another app went through
    /// `TerminalText.fitted(_:toCells:)`.
    public static func drawRow(_ row: Int, _ text: String) -> String {
        moveCursor(row: row, column: 0) + eraseLine + text
    }

    /// Draws `untrusted` text from another app as the top row, over
    /// whatever was there. The text goes through `TerminalText.fitted` and
    /// is cut to `columns` cells; negative `columns` count as 0.
    public static func titleRow(_ untrusted: String, columns: Int) -> String {
        moveCursor(row: 0, column: 0) + eraseLine
            + TerminalText.fitted(untrusted, toCells: max(columns, 0))
    }

    /// The private modes `enableInput(modes)` turns on, in order.
    private static func inputModes(_ modes: InputModes) -> [PrivateMode] {
        let pixels: [PrivateMode] = modes.mouse == .pixels ? [.pixelMouse] : []
        return [.mouseButtons, .mouseDrags, .sgrMouse] + pixels + [.focusEvents, .bracketedPaste]
    }

    private static func privateMode(_ mode: PrivateMode, _ change: ModeChange) -> String {
        csi + "?\(mode.rawValue)" + change.rawValue
    }

    /// `position` + 1, with negatives as 0. `UInt` holds `Int.max + 1`.
    private static func oneBased(_ position: Int) -> UInt {
        UInt(max(position, 0)) + 1
    }
}
