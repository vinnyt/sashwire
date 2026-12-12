import SashwireCore
import Testing

@testable import SashwireCLI

@Suite("Shown window's title row")
struct ShownWindowTests {
    // Window 42 of Safari, as the pane shows it.
    private let shown = Self.shown(ShowRig.window)

    // The left pane of the fixtures, 39 columns wide.
    private static let left = PaneCanvas(PaneFixtures.left, in: PaneFixtures.terminal)

    // The right pane of the fixtures, from column 40.
    private static let right = PaneCanvas(PaneFixtures.right, in: PaneFixtures.terminal)

    // Window 42 of Safari titled with wide characters, then an escape
    // sequence that would clear the screen.
    private static let hostile = Self.safari(
        String(repeating: "東", count: 30) + "\u{1B}[2J" + "x")

    // `window` shown from the command line.
    private static func shown(_ window: ResolvedWindow) -> ShownWindow {
        ShownWindow(
            window: window, origin: .command,
            forwarder: InputForwarder(windowID: window.window.id, keyboard: .legacy))
    }

    // Window 42 of Safari, titled `title`.
    private static func safari(_ title: String) -> ResolvedWindow {
        ResolvedWindow(
            app: AppFixtures.safari(title: title),
            window: WindowEntry(id: 42, title: title, width: 1440, height: 900))
    }

    @Test("in the one pane the title row is 1.1's")
    func titleOnePane() {
        let expected = TerminalControl.drawRow(
            0, WindowTitle.row(ShowRig.title, extra: 0, columns: 80))

        #expect(shown.titleRow(on: .whole(columns: 80, rows: 24)) == expected)
    }

    @Test("in the one pane the follow notice is 1.1's")
    func noticeOnePane() {
        var shown = shown
        shown.follow = .followed(notice: "Safari — B, after A closed", ticks: 0)

        let row = shown.titleRow(on: .whole(columns: 80, rows: 24))

        #expect(row == TerminalControl.titleRow("Safari — B, after A closed", columns: 80))
    }

    // Review Focus 1.
    @Test("a hostile title beside another pane stays in its title row")
    func hostileTitleBeside() {
        let row = Self.shown(Self.hostile).titleRow(on: Self.left)

        // 9 cells of "Safari — ", 14 of the wide characters, an ellipsis.
        #expect(row.contains("Safari — " + String(repeating: "東", count: 14) + "…"))
        #expect(DrawnCells(row, in: PaneFixtures.terminal).lie(in: PaneFixtures.left.title))
        #expect(!row.contains("\u{1B}[2J"))
    }

    @Test("the closed notice beside another pane stays in its title row")
    func closedBeside() {
        var shown = Self.shown(Self.hostile)
        shown.follow = .waiting(ticks: 0)

        let row = shown.titleRow(on: Self.left)

        #expect(row.contains("Safari — 東"))
        #expect(row.hasSuffix(WindowPicker.closedSuffix))
        #expect(DrawnCells(row, in: PaneFixtures.terminal).lie(in: PaneFixtures.left.title))
    }

    // A terminal joins a character that extends the one before it to the
    // cell left of the cursor: from the right pane's first cell, the
    // divider's. The app names start with a combining mark, VS16 and an
    // emoji modifier; `CellWidth` counts the last two as two cells.
    @Test(
        "a title that starts with a joining character beside another pane stays in its title row",
        arguments: [
            ("\u{301}Safari", "Safari"), ("\u{FE0F}東", "東"), ("\u{1F3FB}Safari", "Safari"),
        ])
    func leadingJoinerBeside(name: String, shown: String) {
        let window = AppFixtures.window(7, "GitHub")
        let app = AppFixtures.app(name, windows: [window])

        let row = Self.shown(ResolvedWindow(app: app, window: window)).titleRow(on: Self.right)

        #expect(row.hasSuffix(shown + " — GitHub"))
        #expect(DrawnCells(row, in: PaneFixtures.terminal).lie(in: PaneFixtures.right.title))
    }
}
