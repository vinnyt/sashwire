import Foundation
import SashwireAppCore
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

// The picker, `sashwire launch` and switching windows, as in
// `EndToEndTests`: the CLI against an `AppSession` over a real socket pair,
// with fakes only at the edges, the scanner and launcher among them.
@Suite("End to end: picker and launch", .timeLimit(.minutes(1)))
struct PickerEndToEndTests {
    typealias Rig = EndToEndRig

    // Window 42 and Safari as the app session lists `Rig.safari`.
    static let github = WindowEntry(id: 42, title: "GitHub", width: 1440, height: 900)
    static let safari = AppEntry(
        pid: 100, bundleID: "com.apple.Safari", name: "Safari", windows: [github])
    static let shown = ResolvedWindow(app: safari, window: github)

    // Notes, process 77, with its window 7, "Groceries".
    static let notesWindow = CatalogWindow(
        id: 7, layer: 0, appPID: 77, bundleID: "com.apple.Notes", appName: "Notes",
        title: "Groceries", frame: Rig.rect(200, 200, 800, 600), isOnScreen: true)

    // Notes' bundle in /System/Applications, as the scanner reads it.
    static let notesBundle = ScannedBundle(
        folder: .system, fileName: "Notes.app",
        url: URL(filePath: "/System/Applications/Notes.app"), bundleID: "com.apple.Notes",
        displayName: "Notes", bundleName: "Notes")

    // The answer of a terminal with Kitty keys (flags 31) that knows mode
    // 1016 (reset): graphics accepted, then the flags, 1016's setting, DA1.
    // Esc then needs no idle timer, which the rig's sleeper never fires.
    static let kittyOK = "\u{1B}_Gi=31;OK\u{1B}\\\u{1B}[?31u\u{1B}[?1016;2$y\u{1B}[?62c"

    // Keys in Kitty mode, from ghostty-1.4.0-macos-kitty.tsv: the prefix
    // Ctrl-] as a key event, row "prefix ctrl+], then tab, q and space",
    // then w (119) or q (113) as that row sends q; Esc as a key event.
    static let kittyWindowsKeys = "\u{1B}[93;5u\u{1B}[119;;119u"
    static let kittyQuitKeys = "\u{1B}[93;5u\u{1B}[113;;113u"
    static let kittyEscape = "\u{1B}[27u"

    // The cleanup's last write in a Kitty terminal: the modes off and the
    // flags popped, the session left, then the drain's DA1 query.
    static let leaveKitty =
        TerminalControl.disableInput(InputModes(keyboard: .kitty, mouse: .pixels))
        + FrameDrawing.endSession + TerminalControl.deviceAttributesQuery

    // Clears the screen and draws window 42's title row: what showing it
    // from the picker writes first.
    static let titleWrite =
        TerminalControl.clearScreen
        + TerminalControl.titleRow(shown.title, columns: Rig.fullSize.columns)

    // A run that ended with the person quitting.
    static let quit = CLIOutcome(exitCode: .success, standardOutput: "", standardError: "")

    @Test("the picker lists, Enter shows, the first frame is drawn, prefix q quits")
    func pickerEndToEnd() async throws {
        let rig = Rig(terminal: FakeTerminal(.size(Rig.fullSize)))
        async let outcome = rig.run([])
        await rig.terminal.waitForWrites(1)
        rig.terminal.type(Rig.ok)
        // The probe, entering the session, the first page, the list's page.
        await rig.terminal.waitForWrites(4)

        rig.terminal.type("\r")
        await rig.log.wait(for: .sharing(windowID: 42))
        let start = try #require(rig.capture.started.first)
        start.sink.deliver(Rig.frame)
        await rig.terminal.waitForWrites(6)
        // Ctrl-] then q in a legacy terminal, from
        // ghostty-1.4.0-macos-legacy.tsv, row "ctrl+]".
        rig.terminal.type("\u{1D}q")

        let result = await outcome
        await rig.transport.finish()
        #expect(result == Self.quit)
        var listed = WindowPicker()
        listed.listed([Self.safari])
        let writes = [
            Self.screen(WindowPicker()), Self.screen(listed), Self.titleWrite,
        ].map { Data($0.utf8) }
        #expect(
            Array(rig.terminal.written.dropFirst(2)) == writes + [try Self.drawing, Rig.leave])
        #expect(start.stream.stopCount == 1)
        #expect(await rig.registry.current().isEmpty)
    }

    @Test("sashwire launch starts an app and reports its windows")
    func launchEndToEnd() async {
        let rig = Rig(
            windows: [Rig.safari, Self.notesWindow], bundles: [Self.notesBundle],
            launcher: FakeLauncher(.started(pid: 77)))

        let outcome = await rig.run(["launch", "Notes"])
        await rig.transport.finish()

        #expect(outcome.exitCode == .success)
        #expect(outcome.standardOutput == LaunchFlow.started("Notes", windows: 1) + "\n")
        #expect(outcome.standardError.isEmpty)
        #expect(rig.launcher.opened == [Self.notesBundle.url])
        #expect(rig.terminal.calls.isEmpty)
        #expect(rig.terminal.written.isEmpty)
    }

    @Test("prefix w and Esc round-trip over the socket")
    func switchEndToEnd() async throws {
        let rig = Rig(terminal: FakeTerminal(.size(Rig.fullSize)))
        async let outcome = rig.run(["show", "Safari"])
        let first = try await rig.startShowing(answer: Self.kittyOK)
        first.sink.deliver(Rig.frame)
        await rig.terminal.waitForWrites(Rig.openingWrites + 1)

        rig.terminal.type(Self.kittyWindowsKeys)
        await rig.log.wait(for: .stoppedSharing(windowID: 42))
        // The images deleted, the picker's first page, the list's page.
        await rig.terminal.waitForWrites(Rig.openingWrites + 4)
        #expect(first.stream.stopCount == 1)
        #expect(await rig.registry.current().isEmpty)

        rig.terminal.type(Self.kittyEscape)
        await rig.log.wait(for: .sharing(windowID: 42), count: 2)
        let second = try #require(rig.capture.started.last)
        second.sink.deliver(Rig.frame)
        await rig.terminal.waitForWrites(Rig.openingWrites + 6)
        rig.terminal.type(Self.kittyQuitKeys)

        let result = await outcome
        await rig.transport.finish()
        #expect(result == Self.quit)
        var back = WindowPicker()
        back.returnWindow = Self.shown
        let backPage = Self.screen(back)
        back.listed([Self.safari])
        let drawing = try Self.drawing
        let pages = [FrameDrawing.deleteImages, backPage, Self.screen(back), Self.titleWrite]
        #expect(
            Array(rig.terminal.written.dropFirst(Rig.openingWrites))
                == [drawing] + pages.map { Data($0.utf8) }
                + [drawing, Data(Self.leaveKitty.utf8)])
        #expect(backPage.contains(WindowPicker.backFooter))
        #expect(rig.capture.started.count == 2)
        #expect(second.stream.stopCount == 1)
        #expect(await rig.registry.current().isEmpty)
    }

    // The app opens no new window, so the session waits for one, asking
    // for the list on each tick of the follow's ticker, until the limit.
    // The catalog still lists window 42, which the app had when the show
    // started: it is not followed. The hint's ticker never ticks; every
    // other sleep waits for `advance()`.
    @Test("a shown window that closes with no new window in time brings the picker back")
    func closedEndToEnd() async throws {
        let sleeper = FakeSleeper(.stepped, holding: ShownWindow.hintInterval)
        let rig = Rig(terminal: FakeTerminal(.size(Rig.fullSize)))
        async let outcome = rig.run(["show", "Safari"], sleeper: sleeper)
        let start = try await rig.startShowing()
        start.sink.deliver(Rig.frame)
        await rig.terminal.waitForWrites(Rig.openingWrites + 1)

        start.sink.end(.windowClosed)
        await rig.terminal.waitForWrites(Rig.openingWrites + 2)
        // Each step lets the follow's ticker tick once; it sleeps again
        // after posting. An advance before it sleeps is kept for it.
        for _ in 0..<Int(WindowFollow.limit / WindowFollow.interval) {
            sleeper.advance()
            await sleeper.waitForPark()
        }
        // The images deleted, the picker's first page, the list's page.
        await rig.terminal.waitForWrites(Rig.openingWrites + 5)
        // Ctrl-] then q in a legacy terminal, from
        // ghostty-1.4.0-macos-legacy.tsv, row "ctrl+]".
        rig.terminal.type("\u{1D}q")

        let result = await outcome
        await rig.transport.finish()
        #expect(result == Self.quit)
        var picker = WindowPicker()
        picker.note(WindowPicker.closedNotice(Self.shown.title))
        let noticePage = Self.screen(picker)
        picker.listed([Self.safari])
        let drawing = try Self.drawing
        let closedRow = TerminalControl.drawRow(0, Self.shown.title + WindowPicker.closedSuffix)
        let pages = [closedRow, FrameDrawing.deleteImages, noticePage, Self.screen(picker)]
        #expect(
            Array(rig.terminal.written.dropFirst(Rig.openingWrites))
                == [drawing] + pages.map { Data($0.utf8) } + [Rig.leave])
        #expect(noticePage.contains(WindowPicker.quitFooter))
        #expect(start.stream.stopCount == 1)
        #expect(await rig.registry.current().isEmpty)
    }

    // The bytes that draw `Rig.frame` where the pane shows it, as the first
    // image of a show.
    static var drawing: Data {
        get throws {
            try #require(
                FrameDrawing.whole(Rig.frame, at: Rig.placement, band: .lowest, clearing: .all))
        }
    }

    // The page `picker` draws on the rig's terminal.
    static func screen(_ picker: WindowPicker) -> String {
        var picker = picker
        let size = Rig.fullSize
        let rows = size.rows
        let terminal = TerminalSize(columns: size.columns, rows: rows, cellWidth: 0, cellHeight: 0)
        let canvas = PaneCanvas(
            cells: CellRect(column: 0, row: 0, columns: size.columns, rows: rows), in: terminal)
        return PickerText.screen(picker.page(terminalRows: rows), on: canvas)
    }
}
