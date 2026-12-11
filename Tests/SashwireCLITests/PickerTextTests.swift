import SashwireCore
import Testing

@testable import SashwireCLI

@Suite("Picker page text")
struct PickerTextTests {
    private static let title = "Sashwire — pick a window"
    private static let counts = "2 apps · 3 windows"
    private static let footer = "↑↓ move · Esc quit"

    // Ten one-column lines, "App 0" to "App 9".
    private static let tenApps = (0..<10).map { line("App \($0)") }

    // Names another app could report: escape sequences (7-bit and C1), a
    // bidi override, wide characters and a 4 096-byte name.
    private static let hostile = [
        "\u{1B}[2JEvil\u{9B}2J",
        "\u{202E}gnp.exe",
        String(repeating: "東京", count: 40),
        String(repeating: "x", count: 4096),
    ]

    private static func page(
        _ lines: [PickerLine] = [],
        selected: Int? = nil,
        top: Int = 0,
        counts: String = counts,
        notice: String? = nil,
        query: String = "",
        banner: String? = nil
    ) -> PickerPage {
        PickerPage(
            title: title, counts: counts, notice: notice.map { PickerNotice(text: $0) },
            query: query, banner: banner, lines: lines, selected: selected, top: top,
            footer: footer)
    }

    private static func line(
        _ primary: String, _ secondary: String = "", _ style: PickerLine.Style = .plain
    ) -> PickerLine {
        PickerLine(primary: primary, secondary: secondary, style: style)
    }

    // `text` without the picker's own SGR sequences: what the terminal shows.
    private static func shown(_ text: String) -> String {
        [PickerText.SGR.reverse, PickerText.SGR.dim, PickerText.SGR.reset].reduce(text) {
            $0.replacing($1, with: "")
        }
    }

    // Cells shown before the first `needle` in `text`; nil when it's absent.
    private static func cells(before needle: String, in text: String) -> Int? {
        let visible = shown(text)
        guard let range = visible.firstRange(of: needle) else {
            return nil
        }
        return CellWidth.of(String(visible[..<range.lowerBound]))
    }

    @Test("the header puts the counts at the right edge")
    func headerCounts() {
        let text = PickerText.rowTexts(Self.page(), columns: 60, rows: 10)

        #expect(CellWidth.of(text[0]) == 60 && text[0].hasSuffix("2 apps · 3 windows"))
        #expect(text[0].hasPrefix(Self.title))
    }

    @Test("the header is the title alone when the counts don't fit or are empty")
    func headerWithoutCounts() {
        let needed = CellWidth.of(Self.title) + 2 + CellWidth.of(Self.counts)

        let fits = PickerText.rowTexts(Self.page(), columns: needed, rows: 10)
        let tight = PickerText.rowTexts(Self.page(), columns: needed - 1, rows: 10)
        let empty = PickerText.rowTexts(Self.page(counts: ""), columns: 60, rows: 10)

        #expect(fits[0].hasSuffix(Self.counts))
        #expect(tight[0] == Self.title)
        #expect(empty[0] == Self.title)
    }

    @Test("a notice replaces the header")
    func noticeHeader() {
        let page = Self.page(notice: "Safari — GitHub closed")

        let text = PickerText.rowTexts(page, columns: 60, rows: 10)

        #expect(text[0] == "Safari — GitHub closed")
    }

    @Test("the filter row shows the query after the prompt, then the cursor")
    func filterRow() {
        let text = PickerText.rowTexts(Self.page(query: "not"), columns: 60, rows: 10)

        #expect(text[1] == "> not▏")
    }

    @Test("a long query is cut so the cursor stays on the row")
    func longQuery() {
        let page = Self.page(query: String(repeating: "q", count: 50))

        let text = PickerText.rowTexts(page, columns: 20, rows: 10)

        #expect(CellWidth.of(text[1]) == 20)
        #expect(text[1].hasPrefix("> q") && text[1].hasSuffix("…▏"))
    }

    @Test("rows line up in an app column of at most 24 cells")
    func appColumn() {
        let lines = [
            Self.line("Notes", "Groceries"),
            Self.line("Safari", "GitHub"),
            Self.line("A long name with no title"),
        ]
        let long = String(repeating: "a", count: 40)
        let wideLines = [Self.line(long, "Title"), Self.line("Notes", "Ideas")]

        let text = PickerText.rowTexts(Self.page(lines, selected: 1), columns: 80, rows: 10)
        let wide = PickerText.rowTexts(Self.page(wideLines), columns: 80, rows: 10)

        // The marker (2), the widest name with a title, "Safari" (6), the gap (2).
        #expect(Self.cells(before: "Groceries", in: text[2]) == 10)
        #expect(Self.cells(before: "GitHub", in: text[3]) == 10)
        #expect(text[4] == "  A long name with no title")
        #expect(PickerText.appColumnCells == 24)
        #expect(Self.cells(before: "Title", in: wide[2]) == 2 + PickerText.appColumnCells + 2)
        #expect(Self.cells(before: "Ideas", in: wide[3]) == 2 + PickerText.appColumnCells + 2)
        #expect(wide[2].hasPrefix("  " + String(repeating: "a", count: 23) + "…  Title"))
    }

    @Test("the selected row is reverse video across the width")
    func selectedRow() {
        let lines = [Self.line("Notes", "Groceries"), Self.line("Notes", "Work log")]

        let text = PickerText.rowTexts(Self.page(lines, selected: 1), columns: 40, rows: 10)

        #expect(text[3].hasPrefix(PickerText.SGR.reverse + "▸ Notes  Work log"))
        #expect(text[3].hasSuffix(PickerText.SGR.reset))
        #expect(CellWidth.of(Self.shown(text[3])) == 40)
        #expect(text[2] == "  Notes  Groceries")
    }

    @Test("a detail line dims only its second column; a dim line dims all its text")
    func dimStyles() {
        let lines = [
            Self.line("Xcode", "Xcode-beta.app · /Applications", .dimDetail),
            Self.line("Starting Notes…", "", .dim),
        ]
        let dim = PickerText.SGR.dim
        let reset = PickerText.SGR.reset

        let text = PickerText.rowTexts(Self.page(lines), columns: 80, rows: 10)

        #expect(text[2] == "  Xcode  " + dim + "Xcode-beta.app · /Applications" + reset)
        #expect(text[3] == "  " + dim + "Starting Notes…" + reset)
    }

    @Test("a dim part of the selected row keeps the reverse video after it")
    func dimInSelectedRow() {
        let lines = [Self.line("Xcode", "Xcode-beta.app", .dimDetail)]

        let text = PickerText.rowTexts(Self.page(lines, selected: 0), columns: 40, rows: 10)

        #expect(text[2].contains(PickerText.SGR.reset + PickerText.SGR.reverse))
        #expect(text[2].hasSuffix(PickerText.SGR.reset))
        #expect(CellWidth.of(Self.shown(text[2])) == 40)
    }

    @Test("the banner is one dim row above the lines")
    func banner() {
        let page = Self.page([Self.line("Launch…")], banner: "No windows match")

        let text = PickerText.rowTexts(page, columns: 40, rows: 10)

        #expect(text[2] == "  " + PickerText.SGR.dim + "No windows match" + PickerText.SGR.reset)
        #expect(text[3] == "  Launch…")
        #expect(PickerText.listRows(terminalRows: 10, banner: true) == 6)
        #expect(PickerText.listRows(terminalRows: 10, banner: false) == 7)
    }

    @Test("hidden rows are counted in the footer")
    func hiddenCounts() {
        // 8 rows: the header, the filter, 5 lines and the footer.
        let text = PickerText.rowTexts(Self.page(Self.tenApps, top: 3), columns: 80, rows: 8)

        #expect(PickerText.hiddenAbove(3) == "3 more above · ")
        #expect(PickerText.hiddenBelow(5) == "5 more below · ")
        #expect(text.count == 8)
        #expect(text[2] == "  App 3" && text[6] == "  App 7")
        #expect(text[7] == PickerText.hiddenAbove(3) + PickerText.hiddenBelow(2) + Self.footer)
    }

    @Test("the footer counts only the side that hides rows, and blank rows fill the gap")
    func oneSideHidden() {
        let atStart = PickerText.rowTexts(Self.page(Self.tenApps), columns: 80, rows: 8)
        let atEnd = PickerText.rowTexts(Self.page(Self.tenApps, top: 5), columns: 80, rows: 8)
        let three = Self.page(Array(Self.tenApps.prefix(3)))
        let all = PickerText.rowTexts(three, columns: 80, rows: 8)

        #expect(atStart[7] == PickerText.hiddenBelow(5) + Self.footer)
        #expect(atEnd[7] == PickerText.hiddenAbove(5) + Self.footer)
        #expect(all[7] == Self.footer)
        #expect(all[5].isEmpty && all[6].isEmpty)
    }

    @Test("hostile text stays inside its row", arguments: [10, 33, 80])
    func hostileTextStaysInRow(columns: Int) {
        let lines = Self.hostile.flatMap { name in
            [Self.line(name, name), Self.line(name, name, .dimDetail), Self.line(name, "", .dim)]
        }
        let listed = PickerPage(
            title: Self.hostile[1], counts: Self.hostile[2], notice: nil,
            query: Self.hostile[0] + Self.hostile[3], banner: Self.hostile[3], lines: lines,
            selected: 1, top: 0, footer: Self.hostile[0])
        var noticed = listed
        // The suffix is the CLI's own, but it is fitted all the same.
        noticed.notice = PickerNotice(
            text: Self.hostile[0] + Self.hostile[1] + Self.hostile[2], suffix: Self.hostile[0])
        noticed.selected = 4

        for page in [listed, noticed] {
            for row in PickerText.rowTexts(page, columns: columns, rows: 20) {
                let scalars = Self.shown(row).unicodeScalars

                #expect(!scalars.contains { ["\u{1B}", "\u{9B}", "\u{202E}"].contains($0) })
                #expect(CellWidth.of(Self.shown(row)) <= columns)
            }
        }
    }

    @Test("three rows hold the header, the filter and one row")
    func threeRowTerminal() {
        let lines = (0..<5).map { Self.line("App \($0)", "Window") }

        let text = PickerText.rowTexts(Self.page(lines, selected: 2, top: 2), columns: 10, rows: 3)

        #expect(PickerText.listRows(terminalRows: 3, banner: false) == 1)
        #expect(text.count == 3)
        #expect(text[0].hasPrefix("Sashwire"))
        #expect(text[1].hasPrefix("> "))
        #expect(text[2].hasPrefix(PickerText.SGR.reverse + "▸ App 2"))
        #expect(text.allSatisfy { CellWidth.of(Self.shown($0)) <= 10 })
    }

    @Test("the footer takes the last row from four rows up")
    func fourRowTerminal() {
        let page = Self.page(Self.tenApps, counts: "")

        let text = PickerText.rowTexts(page, columns: 80, rows: 4)

        #expect(PickerText.listRows(terminalRows: 4, banner: false) == 1)
        #expect(text == [Self.title, "> ▏", "  App 0", PickerText.hiddenBelow(9) + Self.footer])
    }

    @Test("fewer than three rows keep only the rows that fit", arguments: [2, 1, 0, -1])
    func tinyTerminal(rows: Int) {
        let page = Self.page(Self.tenApps, banner: "Reading windows…")

        let text = PickerText.rowTexts(page, columns: 40, rows: rows)

        #expect(text.count == max(rows, 0))
        #expect(PickerText.listRows(terminalRows: rows, banner: true) == 0)
    }

    @Test("a scroll position past either end draws what is there and doesn't trap")
    func topOutOfRange() {
        let past = PickerText.rowTexts(Self.page(Self.tenApps, top: 50), columns: 80, rows: 8)
        let before = PickerText.rowTexts(Self.page(Self.tenApps, top: -3), columns: 80, rows: 8)

        #expect(past[2].isEmpty && past[7] == PickerText.hiddenAbove(10) + Self.footer)
        #expect(before[2] == "  App 0")
        #expect(
            PickerText.lineIndex(atScreenRow: 2, page: Self.page(Self.tenApps, top: 50), rows: 8)
                == nil)
    }

    @Test("a click maps to the line under it")
    func clickRow() {
        let page = Self.page(Self.tenApps, top: 3)
        let banner = Self.page(Self.tenApps, banner: "Reading windows…")
        let short = Self.page(Array(Self.tenApps.prefix(2)))

        #expect(PickerText.lineIndex(atScreenRow: 2, page: page, rows: 8) == 3)
        #expect(PickerText.lineIndex(atScreenRow: 6, page: page, rows: 8) == 7)
        for row in [-1, 0, 1, 7, 8] {
            #expect(PickerText.lineIndex(atScreenRow: row, page: page, rows: 8) == nil)
        }
        #expect(PickerText.lineIndex(atScreenRow: 2, page: banner, rows: 8) == nil)
        #expect(PickerText.lineIndex(atScreenRow: 3, page: banner, rows: 8) == 0)
        #expect(PickerText.lineIndex(atScreenRow: 4, page: short, rows: 8) == nil)
    }

    @Test("the screen draws every row in place")
    func screen() {
        let page = Self.page([Self.line("Notes", "Groceries")], selected: 0)
        let rows = PickerText.rowTexts(page, columns: 40, rows: 5)

        let screen = PickerText.screen(page, on: .whole(columns: 40, rows: 5))

        let drawn = rows.enumerated().map { TerminalControl.drawRow($0.offset, $0.element) }
        #expect(screen == drawn.joined())
        #expect(screen.hasSuffix(TerminalControl.drawRow(4, Self.footer)))
    }
}

extension PickerTextTests {
    // Which rows a short terminal keeps, and titles that show nothing.
    @Suite("Picker page text: short terminals and blank titles")
    struct ShortAndBlank {
        private static let banner = "No windows match"
        private static let bannerRow = "  " + PickerText.SGR.dim + banner + PickerText.SGR.reset

        // Two lines under a banner, with no counts in the header.
        private static let twoLines = PickerTextTests.page(
            Array(PickerTextTests.tenApps.prefix(2)), counts: "", banner: banner)

        // The line index under each screen row of `twoLines`.
        private static func indices(rows: Int) -> [Int?] {
            (0..<rows).map { PickerText.lineIndex(atScreenRow: $0, page: twoLines, rows: rows) }
        }

        @Test("three rows keep one line rather than the banner")
        func threeRowsWithBanner() {
            let text = PickerText.rowTexts(Self.twoLines, columns: 80, rows: 3)

            #expect(text == [PickerTextTests.title, "> ▏", "  App 0"])
            #expect(PickerText.listRows(terminalRows: 3, banner: true) == 1)
            #expect(Self.indices(rows: 3) == [nil, nil, 0])
        }

        @Test("four rows add the banner above the line, without the footer")
        func fourRowsWithBanner() {
            let text = PickerText.rowTexts(Self.twoLines, columns: 80, rows: 4)

            #expect(text == [PickerTextTests.title, "> ▏", Self.bannerRow, "  App 0"])
            #expect(PickerText.listRows(terminalRows: 4, banner: true) == 1)
            #expect(Self.indices(rows: 4) == [nil, nil, nil, 0])
        }

        @Test("five rows add the footer, which counts the hidden line")
        func fiveRowsWithBanner() {
            let text = PickerText.rowTexts(Self.twoLines, columns: 80, rows: 5)

            let footer = PickerText.hiddenBelow(1) + PickerTextTests.footer
            #expect(text == [PickerTextTests.title, "> ▏", Self.bannerRow, "  App 0", footer])
            #expect(PickerText.listRows(terminalRows: 5, banner: true) == 1)
            #expect(Self.indices(rows: 5) == [nil, nil, nil, 0, nil])
        }

        @Test("without lines the banner shows from three rows and the footer from four")
        func noLinesKeepBanner() {
            let page = PickerTextTests.page(counts: "", banner: Self.banner)

            let three = PickerText.rowTexts(page, columns: 80, rows: 3)
            let four = PickerText.rowTexts(page, columns: 80, rows: 4)

            #expect(three == [PickerTextTests.title, "> ▏", Self.bannerRow])
            #expect(four == [PickerTextTests.title, "> ▏", Self.bannerRow, PickerTextTests.footer])
        }

        @Test("a title that shows nothing takes no column and doesn't widen it")
        func blankSecondary() {
            let lines = [
                PickerTextTests.line("A long app name", " \u{1B}\t\u{200B}"),
                PickerTextTests.line("Notes", "Ideas"),
            ]

            let text = PickerText.rowTexts(PickerTextTests.page(lines), columns: 80, rows: 10)

            #expect(text[2] == "  A long app name")
            // The marker (2), "Notes" (5), the gap (2).
            #expect(PickerTextTests.cells(before: "Ideas", in: text[3]) == 9)
        }
    }
}
