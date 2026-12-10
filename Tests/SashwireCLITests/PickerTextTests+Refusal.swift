import SashwireCore
import Testing

@testable import SashwireCLI

extension PickerTextTests {
    // The app's refusal of a list: it takes the rows the list leaves empty,
    // after its lines, wrapped at spaces, so a message longer than a row
    // shows whole. Lines keep their rows whatever the width.
    @Suite("Picker page text: a refused list")
    struct Refusal {
        private static let title = "Sashwire — pick a window"
        private static let footer = "↑↓ move · Esc quit"

        // A refusal longer than a 30-column row. At 28 cells, the row
        // without its 2-cell indent, it wraps into these three rows.
        private static let message =
            "Setup isn't finished on this Mac. Finish it at the Mac first, then try again."
        private static let wrapped = [
            "Setup isn't finished on this", "Mac. Finish it at the Mac", "first, then try again.",
        ]

        // The window list's pinned row, the only line of a refused list.
        private static let launch = PickerLine(primary: "Launch…", secondary: "", style: .plain)

        // A page whose list `message` refused, with `lines` left.
        private static func refused(_ lines: [PickerLine] = [launch], message: String = message)
            -> PickerPage
        {
            PickerPage(
                title: title, counts: "", notice: nil, query: "", banner: nil, refusal: message,
                lines: lines, selected: nil, top: 0, footer: footer)
        }

        // The row that draws `text` of the refusal: indented and dim.
        private static func row(_ text: String) -> String {
            "  " + PickerText.SGR.dim + text + PickerText.SGR.reset
        }

        @Test("a refusal wraps at spaces in the rows after the lines")
        func wraps() {
            let text = PickerText.rowTexts(Self.refused(), columns: 30, rows: 10)

            let refusal = Self.wrapped.map(Self.row)
            #expect(
                text == [Self.title, "> ▏", "  Launch…"] + refusal + ["", "", "", Self.footer])
        }

        @Test("with no lines, the refusal starts right under the filter")
        func noLines() {
            let text = PickerText.rowTexts(Self.refused([]), columns: 30, rows: 6)

            #expect(text == [Self.title, "> ▏"] + Self.wrapped.map(Self.row) + [Self.footer])
        }

        // Short terminals keep the header, the filter and a line first, as
        // for the banner; the footer comes from 4 rows up, before the
        // refusal's second row. The last row the refusal gets takes the
        // rest of it, cut with an ellipsis.
        @Test("on a short terminal the refusal gets the rows left, its last one cut")
        func shortTerminal() {
            let three = PickerText.rowTexts(Self.refused(), columns: 30, rows: 3)
            let four = PickerText.rowTexts(Self.refused(), columns: 30, rows: 4)
            let six = PickerText.rowTexts(Self.refused(), columns: 30, rows: 6)

            let top = [Self.title, "> ▏", "  Launch…"]
            #expect(three == top)
            #expect(four == top + [Self.row("Setup isn't finished on thi…")])
            #expect(
                six == top + [
                    Self.row(Self.wrapped[0]), Self.row("Mac. Finish it at the Mac f…"),
                    Self.footer,
                ])
        }

        @Test("a word wider than a row is cut on a row of its own")
        func longWord() {
            let word = String(repeating: "x", count: 40)
            let page = Self.refused([], message: "Short " + word + " end")

            let text = PickerText.rowTexts(page, columns: 20, rows: 6)

            let cut = String(repeating: "x", count: 17) + "…"
            #expect(Array(text[2..<5]) == [Self.row("Short"), Self.row(cut), Self.row("end")])
        }

        @Test("a click maps to the line above a refusal, never to the refusal")
        func clickAboveRefusal() {
            let page = Self.refused()

            let indices = (0..<10).map {
                PickerText.lineIndex(atScreenRow: $0, page: page, rows: 10)
            }

            #expect(indices == [nil, nil, 0, nil, nil, nil, nil, nil, nil, nil])
        }

        @Test("hostile text in a refusal stays inside its rows", arguments: [10, 33, 80])
        func hostileRefusal(columns: Int) {
            let hostile =
                "\u{1B}[2JEvil\u{9B}2J \u{202E}gnp.exe " + String(repeating: "東京", count: 40)
                + " " + String(repeating: "x", count: 4096)

            let text = PickerText.rowTexts(
                Self.refused(message: hostile), columns: columns, rows: 20)

            for row in text {
                let shown = [PickerText.SGR.dim, PickerText.SGR.reset].reduce(row) {
                    $0.replacing($1, with: "")
                }
                #expect(
                    !shown.unicodeScalars.contains {
                        ["\u{1B}", "\u{9B}", "\u{202E}"].contains($0)
                    })
                #expect(CellWidth.of(shown) <= columns)
            }
        }
    }
}
