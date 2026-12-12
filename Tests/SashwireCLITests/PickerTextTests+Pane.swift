import SashwireCore
import Testing

@testable import SashwireCLI

extension PickerTextTests {
    // A page drawn on a pane's canvas: as 1.1 drew it when the pane fills
    // the terminal, and only in the pane's cells when it is beside another.
    @Suite("Picker page text: in a pane")
    struct Pane {
        private static let title = "Sashwire — pick a window"
        private static let footer = "↑↓ move · Esc quit"

        // The fixtures' left pane, 39 columns wide, and right pane, from
        // column 40.
        private let left = PaneCanvas(PaneFixtures.left, in: PaneFixtures.terminal)
        private let right = PaneCanvas(PaneFixtures.right, in: PaneFixtures.terminal)

        // A page of `lines`, the first selected, with `notice` in its
        // header.
        private static func page(_ lines: [PickerLine], notice: PickerNotice? = nil) -> PickerPage {
            PickerPage(
                title: title, counts: "1 app · 2 windows", notice: notice, query: "", banner: nil,
                lines: lines, selected: lines.isEmpty ? nil : 0, top: 0, footer: footer)
        }

        // Notes' two windows.
        private static let notes = page([
            PickerLine(primary: "Notes", secondary: "Groceries", style: .plain),
            PickerLine(primary: "Notes", secondary: "Work log", style: .plain),
        ])

        @Test("in the one pane a page draws every row as 1.1 does")
        func pageOnePane() {
            let rows = PickerText.rowTexts(Self.notes, columns: 80, rows: 24)
            let expected = rows.enumerated().map { TerminalControl.drawRow($0.offset, $0.element) }
                .joined()

            #expect(PickerText.screen(Self.notes, on: .whole(columns: 80, rows: 24)) == expected)
        }

        @Test("a page beside another pane fills that pane and nothing else")
        func pageBeside() {
            let drawn = DrawnCells(
                PickerText.screen(Self.notes, on: right), in: PaneFixtures.terminal)

            #expect(drawn.lie(in: right.cells))
            #expect(drawn.cells.contains(DrawnCells.Cell(column: 79, row: 23)))
        }

        // Review Focus 1: an app named with wide characters and an escape
        // sequence that would turn text red.
        @Test("hostile app names in a narrow pane stay in it")
        func hostileNamesBeside() {
            let name = String(repeating: "界", count: 20) + "\u{1B}[31m"
            let page = Self.page([
                PickerLine(primary: name, secondary: "Groceries", style: .plain),
                PickerLine(primary: name, secondary: "", style: .dim),
            ])

            let screen = PickerText.screen(page, on: left)

            #expect(screen.contains("界"))
            #expect(DrawnCells(screen, in: PaneFixtures.terminal).lie(in: left.cells))
            #expect(!screen.contains("\u{1B}[31m"))
        }

        // The closed notice of a window whose app's name starts with a
        // combining mark or a spacing mark: the header starts with it, and a
        // terminal joins it to the cell left of the right pane's first, the
        // divider's.
        @Test(
            "a notice that starts with a joining character beside another pane stays in it",
            arguments: ["\u{301}", "\u{0903}"])
        func leadingJoinerBeside(joiner: String) {
            let notice = WindowPicker.closedNotice(joiner + "Safari — GitHub")
            let page = Self.page([], notice: notice)

            let screen = PickerText.screen(page, on: right)

            #expect(screen.contains("Safari — GitHub closed"))
            #expect(DrawnCells(screen, in: PaneFixtures.terminal).lie(in: right.cells))
        }
    }
}
