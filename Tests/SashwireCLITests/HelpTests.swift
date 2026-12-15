import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

// The key help: prefix ? covers the picker or a window with it, and the
// next key closes it without going anywhere, but for Ctrl-], which arms
// the prefix (`Prefix`). Ctrl-C still quits where it quits without the
// help. Driven a step at a time.
@Suite("Help", .timeLimit(.minutes(1)))
struct HelpTests {
    typealias Loop = ShowFlowLoopTests

    // The prefix, then ?, in legacy keys.
    static let helpKeys = "\u{1D}?"

    // The prefix, then ?, in Kitty keys, as Kitty reports Shift-/.
    static let kittyHelpKeys = LaunchListFlowTests.Keys.help

    // Esc and Ctrl-C in Kitty keys.
    static let kittyEscape = PickerSwitchTests.kittyEscape
    static let kittyInterrupt = LaunchListFlowTests.Keys.interrupt

    // The help over a 24 × 80 terminal.
    static let screen = HelpText.screen(columns: 80, rows: 24)

    @Test("the help lists the bindings that work")
    func helpLines() {
        #expect(HelpText.lines.first == "Keys after Ctrl-]")
        // What the prefix does with each key the help names.
        let named: [(Character, PrefixDecision)] = [("q", .quit), ("w", .windows), ("?", .help)]
        for (key, decision) in named {
            var prefix = PrefixKeys(keyboard: .legacy)
            _ = prefix.decide(PrefixKeys.prefix)
            let press = KeyPress(
                key: .character(key.unicodeScalars.first ?? " "), modifiers: [], action: .press,
                text: String(key))
            #expect(prefix.decide(press) == decision)
            #expect(HelpText.lines.contains { $0.hasPrefix("  \(key) ") })
        }
        for key in PrefixKeys.reserved {
            #expect(!HelpText.lines.contains { $0.hasPrefix("  \(key) ") })
        }
    }

    @Test("the help screen clears, then draws a line a row, fitted, as many as there are rows")
    func helpScreen() {
        let rows = (0..<3).map {
            TerminalControl.drawRow($0, TerminalText.fitted(HelpText.lines[$0], toCells: 12))
        }

        #expect(
            HelpText.screen(columns: 12, rows: 3) == TerminalControl.clearScreen + rows.joined())
        #expect(Self.screen.hasSuffix(TerminalControl.drawRow(6, HelpText.lines[6])))
        #expect(HelpText.screen(columns: 80, rows: 0) == TerminalControl.clearScreen)
    }

    @Test("prefix ? in the picker shows the help; the next key closes it unsent")
    func pickerHelp() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(over: fake, in: terminal)
        var state = start
        state.picker = PickerRig.listing(PickerFlowTests.apps)

        try await flow.read(Data(Self.helpKeys.utf8), &state)
        let opened = state.helpOpen
        try await flow.read(Data("x".utf8), &state)

        #expect(opened)
        #expect(!state.helpOpen)
        // The page without x in the filter.
        let page = PickerRig.screen(PickerRig.listing(PickerFlowTests.apps))
        #expect(terminal.written == [Self.screen, page].map { Data($0.utf8) })
        #expect(await LaunchListFlowTests.sent(fake, state).isEmpty)
    }

    @Test("prefix ? over a window covers the frame; closing redraws it")
    func windowHelp() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(over: fake, in: terminal)
        var state = await Self.showing(start)

        try await flow.read(Data(Self.helpKeys.utf8), &state)
        let opened = terminal.written
        try await flow.read(Data("x".utf8), &state)
        // The redrawn frame is written in the background.
        await flow.output.idle()

        #expect(opened == [FrameDrawing.deleteImages, Self.screen].map { Data($0.utf8) })
        #expect(terminal.written == opened + (try Self.redrawn(Loop.frame(1))))
        #expect(!state.helpOpen)
        #expect(await LaunchListFlowTests.sent(fake, state).isEmpty)
    }

    @Test("a frame while help is open is drawn only after it closes")
    func framesWait() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = await Self.showing(start)
        try await flow.read(Data(Self.helpKeys.utf8), &state)

        await state.inbox.post(.frame(Loop.frame(2)))
        await Self.loopUntilIdle(flow, &state)
        let whileOpen = terminal.written
        let kept = state.shown?.lastFrame
        try await flow.read(Data("x".utf8), &state)
        // The redrawn frame is written in the background.
        await flow.output.idle()

        #expect(whileOpen == [FrameDrawing.deleteImages, Self.screen].map { Data($0.utf8) })
        #expect(kept == Loop.frame(2))
        #expect(terminal.written == whileOpen + (try Self.redrawn(Loop.frame(2))))
    }

    @Test("Ctrl-C with the help open in the picker quits and restores the terminal")
    func interruptQuitsPicker() async {
        let rig = PickerRig()
        async let outcome = rig.run()
        await rig.open()
        rig.terminal.type(Self.helpKeys)
        await rig.terminal.waitForWrites(4)

        rig.terminal.type("\u{3}")
        // Read after Ctrl-C: a dropped Ctrl-C would end the run here.
        rig.terminal.endInput()

        #expect(await outcome == ShowRig.quit)
        #expect(rig.terminal.restoreCount == 1)
        #expect(Array(rig.writtenText.dropFirst(3)) == [Self.screen, ShowRig.leave])
    }

    @Test("Esc with the help open in the picker closes it, and input before it is dropped")
    func escapeClosesInPicker() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = start
        state.modes = ShowRig.kitty
        state.keys = PickerKeys(modes: ShowRig.kitty)

        // ? released, then a paste: neither closes the help nor types.
        let released = "\u{1B}[47:63;2:3u"
        let paste = "\u{1B}[200~abc\u{1B}[201~"
        try await flow.read(Data((Self.kittyHelpKeys + released + paste).utf8), &state)
        let stayed = state.helpOpen
        // Esc would quit the picker: no window to go back to. It comes
        // after the paste guard's window, or the guard would drop it.
        state.eventPostedAt = PasteGuard.window
        try await flow.read(Data(Self.kittyEscape.utf8), &state)

        #expect(stayed)
        #expect(!state.helpOpen)
        let pages = [Self.screen, PickerRig.screen(WindowPicker())]
        #expect(terminal.written == pages.map { Data($0.utf8) })
    }

    @Test("over a drawn window, Ctrl-C closes the help and isn't sent")
    func interruptClosesOverWindow() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(over: fake, in: terminal)
        var state = await Self.showing(start, origin: .picker)

        try await flow.read(Data(Self.helpKeys.utf8), &state)
        try await flow.read(Data("\u{3}".utf8), &state)
        // The redrawn frame is written in the background.
        await flow.output.idle()

        #expect(!state.helpOpen)
        let opened = [FrameDrawing.deleteImages, Self.screen].map { Data($0.utf8) }
        #expect(terminal.written == opened + (try Self.redrawn(Loop.frame(1))))
        #expect(await LaunchListFlowTests.sent(fake, state).isEmpty)
    }

    @Test("before the first frame of a window from the picker, Esc closes the help; Ctrl-C quits")
    func beforeFirstFrame() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = await Self.showing(start, origin: .picker, modes: ShowRig.kitty, frame: nil)

        // In one read: Esc goes to the help, not back to the picker.
        try await flow.read(Data((Self.kittyHelpKeys + Self.kittyEscape).utf8), &state)
        let closed = !state.helpOpen && state.shown != nil
        try await flow.read(Data(Self.kittyHelpKeys.utf8), &state)
        var end: ShowEnd?
        do throws(ShowEnd) {
            try await flow.read(Data(Self.kittyInterrupt.utf8), &state)
        } catch {
            end = error
        }

        #expect(closed)
        #expect(end == .quit)
        let opened = [FrameDrawing.deleteImages, Self.screen].map { Data($0.utf8) }
        #expect(terminal.written == opened + (try Self.redrawn(nil)) + opened)
    }

    // `start` showing window 42 from `origin`, read in `modes`, with
    // `frame` drawn whole at the pane's size; with none, before its first
    // frame. The inbox keeps its frames.
    static func showing(
        _ start: ShowState, origin: ShowOrigin = .command, modes: InputModes = ShowRig.legacy,
        frame: Frame? = Loop.frame(1)
    ) async -> ShowState {
        var state = start
        state.modes = modes
        state.keys = PickerKeys(modes: modes)
        await state.inbox.showFrames(of: [42])
        let forwarder = InputForwarder(windowID: 42, keyboard: modes.keyboard)
        var shown = ShownWindow(
            window: ShowRig.window, origin: origin, forwarder: forwarder, pane: ShowRig.pane)
        if let frame {
            shown.lastFrame = frame
            shown.sent = SentFrame(frame: frame, placement: Loop.fullPlacement)
        }
        state.shown = shown
        return state
    }

    // What closing the help over window 42 writes, with `title` in its
    // title row: the screen cleared under it, then `frame`, if any, drawn
    // whole.
    static func redrawn(_ frame: Frame?, title: String = ShowRig.title) throws -> [Data] {
        let top =
            FrameDrawing.deleteImages + TerminalControl.clearScreen
            + TerminalControl.titleRow(title, columns: 80)
        guard let frame else {
            return [Data(top.utf8)]
        }

        return [Data(top.utf8), try Loop.drawing(frame)]
    }
}
