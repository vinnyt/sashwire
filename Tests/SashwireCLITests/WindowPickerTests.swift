import SashwireCore
import Testing

@testable import SashwireCLI

@Suite("Window picker", .timeLimit(.minutes(1)))
struct WindowPickerTests {
    private static let rows = 24

    // A message Sashwire.app could refuse the list with.
    private static let refusal = "Screen Recording is off."

    // Notes (pid 300) with two windows, 7 and 8; then Safari (pid 100) with
    // window 42.
    private static let notes = AppFixtures.app(
        "Notes",
        windows: [AppFixtures.window(7, "Groceries"), AppFixtures.window(8, "Work log")]
    )
    private static let apps = [notes, AppFixtures.safari]

    // Window `index` of `app`.
    private static func window(_ app: AppEntry, _ index: Int) -> ResolvedWindow {
        ResolvedWindow(app: app, window: app.windows[index])
    }

    // A picker that has listed `apps`.
    private static func listed(_ apps: [AppEntry] = apps) -> WindowPicker {
        var picker = WindowPicker()
        picker.listed(apps)
        return picker
    }

    @Test("Esc quits, or goes back to the window the picker was opened over")
    func escape() {
        var picker = Self.listed()

        #expect(picker.page(terminalRows: Self.rows).footer == WindowPicker.quitFooter)
        #expect(picker.handle(.back, terminalRows: Self.rows) == .leave)

        let shown = Self.window(AppFixtures.safari, 0)
        picker.returnWindow = shown

        #expect(picker.page(terminalRows: Self.rows).footer == WindowPicker.backFooter)
        #expect(picker.handle(.back, terminalRows: Self.rows) == .show(shown))
        #expect(picker.handle(.quit, terminalRows: Self.rows) == .quit)
        #expect(picker.handle(.help, terminalRows: Self.rows) == .help)
    }

    @Test("a list without the window to go back to makes Esc quit; one with it keeps it")
    func escapeAfterClose() {
        var picker = WindowPicker()
        let shown = Self.window(AppFixtures.safari, 0)
        picker.returnWindow = shown

        picker.listed(Self.apps)
        #expect(picker.returnWindow == shown)

        picker.listed([Self.notes])
        #expect(picker.returnWindow == nil)
        #expect(picker.page(terminalRows: Self.rows).footer == WindowPicker.quitFooter)
        #expect(picker.handle(.back, terminalRows: Self.rows) == .leave)
    }

    @Test("Enter shows the selected window")
    func enterShows() {
        var picker = Self.listed()
        #expect(picker.handle(.move(1), terminalRows: Self.rows) == .redraw)
        let workLog = Self.window(Self.notes, 1)
        #expect(picker.handle(.choose, terminalRows: Self.rows) == .show(workLog))

        // The filter leaves only Launch… to choose.
        _ = picker.handle(.type("zzz"), terminalRows: Self.rows)
        #expect(picker.handle(.choose, terminalRows: Self.rows) == .openLaunchList)
    }

    @Test("a click shows the window under it; a click off the lines does nothing")
    func clickShows() {
        var picker = Self.listed()
        let safari = Self.window(AppFixtures.safari, 0)

        // Row 0 is the header, row 1 the filter, rows 2 to 4 the windows,
        // row 5 Launch….
        #expect(picker.handle(.click(row: 4), terminalRows: Self.rows) == .show(safari))
        #expect(picker.list.selected == .window(safari))
        #expect(picker.handle(.click(row: 0), terminalRows: Self.rows) == .redraw)
        #expect(picker.handle(.click(row: 6), terminalRows: Self.rows) == .redraw)
        #expect(picker.list.selected == .window(safari))
    }

    @Test("Page Up and Page Down move by the visible rows; Home and End go to the ends")
    func pageMoves() {
        let many = AppFixtures.app(
            "Many", windows: (1...20).map { AppFixtures.window(UInt32($0), "Window \($0)") })
        var picker = Self.listed([many])
        let rows = 10
        let visible = PickerText.listRows(terminalRows: rows, banner: false)

        // 21 lines: the 20 windows, then Launch… at index 20.
        _ = picker.handle(.pageDown, terminalRows: rows)
        #expect(picker.list.selectedIndex == visible)
        _ = picker.handle(.pageDown, terminalRows: rows)
        _ = picker.handle(.pageDown, terminalRows: rows)
        #expect(picker.list.selectedIndex == 20)
        _ = picker.handle(.pageUp, terminalRows: rows)
        #expect(picker.list.selectedIndex == 20 - visible)
        _ = picker.handle(.first, terminalRows: rows)
        #expect(picker.list.selectedIndex == 0)
        _ = picker.handle(.last, terminalRows: rows)
        #expect(picker.list.selectedIndex == 20)

        // Scrolled to the end, the first line on screen is the top one.
        let top = 21 - visible
        #expect(picker.page(terminalRows: rows).top == top)
        #expect(picker.handle(.click(row: 2), terminalRows: rows) == .show(Self.window(many, top)))

        // With no room for lines, a page is still one row.
        _ = picker.handle(.first, terminalRows: rows)
        _ = picker.handle(.pageDown, terminalRows: 2)
        #expect(picker.list.selectedIndex == 1)
    }

    @Test("a window row shows the app name, then the title; a blank title shows the name alone")
    func rowLines() {
        let terminal = AppFixtures.app(
            "Terminal", windows: [AppFixtures.window(1, "zsh"), AppFixtures.window(2, " \u{200B}")])
        var picker = Self.listed([terminal])

        let page = picker.page(terminalRows: Self.rows)

        #expect(page.title == WindowPicker.title)
        #expect(
            page.lines == [
                PickerLine(primary: "Terminal", secondary: "zsh", style: .plain),
                PickerLine(primary: "Terminal", secondary: "", style: .plain),
                Self.launch,
            ])
        #expect(page.selected == 0 && page.top == 0 && page.banner == nil && page.notice == nil)
    }

    @Test("a refusal replaces the window rows until the list arrives, after Launch…")
    func refusalBanner() {
        var picker = WindowPicker()
        var page = picker.page(terminalRows: Self.rows)
        #expect(page.banner == WindowPicker.reading && page.lines == [Self.launch])

        picker.refused(Self.refusal)
        page = picker.page(terminalRows: Self.rows)
        #expect(picker.status == .refused(Self.refusal))
        #expect(page.refusal == Self.refusal && page.banner == nil)
        #expect(page.lines == [Self.launch] && page.counts.isEmpty)

        picker.listed(Self.apps)
        page = picker.page(terminalRows: Self.rows)
        #expect(picker.status == .listed)
        #expect(page.banner == nil && page.refusal == nil && page.lines.count == 4)

        // A later refresh refused: the windows go again, and Enter shows none.
        picker.refused(Self.refusal)
        #expect(picker.page(terminalRows: Self.rows).lines == [Self.launch])
        #expect(picker.handle(.choose, terminalRows: Self.rows) == .openLaunchList)
    }

    @Test(
        "the notice lasts until the next key",
        arguments: [
            PickerCommand.type("a"), .deleteBackward, .clearQuery, .move(1), .pageUp, .pageDown,
            .first, .last, .choose, .click(row: 0), .back, .quit, .help,
        ]
    )
    func noticeClears(command: PickerCommand) {
        let closed = WindowPicker.closedNotice("Safari — GitHub")
        var picker = Self.listed()
        picker.note(closed)

        // A refresh keeps it.
        picker.listed(Self.apps)
        #expect(picker.page(terminalRows: Self.rows).notice == closed)

        _ = picker.handle(command, terminalRows: Self.rows)

        #expect(picker.notice == nil)
        #expect(picker.page(terminalRows: Self.rows).notice == nil)
    }

    // What answers the picker's list request.
    enum ListAnswer: CaseIterable, Sendable {
        case windows
        case refusal
    }

    // Has `picker` take `answer`.
    private static func take(_ answer: ListAnswer, _ picker: inout WindowPicker) {
        switch answer {
        case .windows:
            picker.listed(apps)
        case .refusal:
            picker.refused(refusal)
        }
    }

    // A refusal then says the same in place of the rows, and a list
    // means setup is done: neither leaves it in the header.
    @Test(
        "a setup notice ends at the next list answer, the windows or a refusal",
        arguments: ListAnswer.allCases)
    func setupNoticeEnds(answer: ListAnswer) {
        let setup = ErrorReply(code: .permissionMissing, message: Self.refusal)
        var picker = WindowPicker()
        picker.note(PickerNotice.refusal(setup))
        let shown = picker.page(terminalRows: Self.rows).notice

        Self.take(answer, &picker)

        #expect(shown == PickerNotice.refusal(setup))
        #expect(picker.notice == nil)
        #expect(picker.page(terminalRows: Self.rows).notice == nil)
    }

    @Test(
        "any other notice outlasts a list answer until the next key",
        arguments: ListAnswer.allCases)
    func standingNoticeStays(answer: ListAnswer) {
        let closed = WindowPicker.closedNotice("Safari — GitHub")
        var picker = WindowPicker()
        picker.note(closed)

        Self.take(answer, &picker)

        #expect(picker.page(terminalRows: Self.rows).notice == closed)
    }

    @Test("the closed notice names the window")
    func closedNotice() {
        var picker = Self.listed()
        picker.note(WindowPicker.closedNotice("Notes"))

        let page = picker.page(terminalRows: Self.rows)

        #expect(PickerText.rowTexts(page, columns: 80, rows: Self.rows)[0] == "Notes closed")
    }

    @Test("a long title is cut so the closed notice still ends with closed", arguments: [80, 20])
    func closedAfterLongTitle(columns: Int) {
        // A browser tab's title: escapes, a bidi override, wide characters.
        let title = "\u{1B}[2J\u{202E}" + String(repeating: "東京 tab · ", count: 30)
        var picker = Self.listed()
        picker.note(WindowPicker.closedNotice(title))

        let page = picker.page(terminalRows: Self.rows)
        let header = PickerText.rowTexts(page, columns: columns, rows: Self.rows)[0]

        #expect(header.hasSuffix(WindowPicker.closedSuffix))
        #expect(CellWidth.of(header) <= columns)
        #expect(!header.unicodeScalars.contains { ["\u{1B}", "\u{202E}"].contains($0) })
    }

    @Test("counts follow the filter")
    func countsFollowFilter() {
        #expect(WindowPicker.counts(apps: 1, windows: 1) == "1 app · 1 window")
        #expect(WindowPicker.counts(apps: 4, windows: 7) == "4 apps · 7 windows")

        var picker = WindowPicker()
        #expect(picker.page(terminalRows: Self.rows).counts.isEmpty)

        picker.listed(Self.apps)
        let all = WindowPicker.counts(apps: 2, windows: 3)
        #expect(picker.page(terminalRows: Self.rows).counts == all)

        _ = picker.handle(.type("NOTES"), terminalRows: Self.rows)
        var page = picker.page(terminalRows: Self.rows)
        #expect(page.query == "NOTES")
        #expect(page.counts == WindowPicker.counts(apps: 1, windows: 2))

        _ = picker.handle(.deleteBackward, terminalRows: Self.rows)
        _ = picker.handle(.type("x"), terminalRows: Self.rows)
        page = picker.page(terminalRows: Self.rows)
        #expect(page.query == "NOTEx")
        #expect(page.counts == WindowPicker.counts(apps: 0, windows: 0))
        #expect(page.banner == WindowPicker.noMatch && page.lines == [Self.launch])

        _ = picker.handle(.clearQuery, terminalRows: Self.rows)
        page = picker.page(terminalRows: Self.rows)
        #expect(page.query.isEmpty && page.banner == nil)
        #expect(page.counts == all)
    }
}

extension WindowPickerTests {
    // The Launch… row's line.
    private static let launch = PickerLine(
        primary: WindowPicker.launchLabel, secondary: "", style: .plain)

    @Test("Launch… is always last and opens the launch list")
    func launchRow() {
        var picker = WindowPicker()
        #expect(picker.page(terminalRows: Self.rows).lines == [Self.launch])
        #expect(picker.handle(.choose, terminalRows: Self.rows) == .openLaunchList)

        picker.listed(Self.apps)
        var page = picker.page(terminalRows: Self.rows)
        #expect(page.lines.count == 4 && page.lines.last == Self.launch && page.selected == 0)
        #expect(page.counts == WindowPicker.counts(apps: 2, windows: 3))

        _ = picker.handle(.last, terminalRows: Self.rows)
        #expect(picker.handle(.choose, terminalRows: Self.rows) == .openLaunchList)

        // Row 0 is the header, row 1 the filter, rows 2 to 4 the windows.
        _ = picker.handle(.first, terminalRows: Self.rows)
        #expect(picker.handle(.click(row: 5), terminalRows: Self.rows) == .openLaunchList)

        // It stays whatever the filter, and isn't counted.
        _ = picker.handle(.type("GitHub"), terminalRows: Self.rows)
        page = picker.page(terminalRows: Self.rows)
        #expect(page.lines.count == 2 && page.lines.last == Self.launch)
        #expect(page.counts == WindowPicker.counts(apps: 1, windows: 1))
    }

    @Test("No windows match sits above Launch…")
    func noMatchAboveLaunch() {
        var picker = Self.listed()
        _ = picker.handle(.type("zzz"), terminalRows: Self.rows)

        let page = picker.page(terminalRows: Self.rows)
        #expect(page.banner == WindowPicker.noMatch)
        #expect(page.lines == [Self.launch] && page.selected == 0)

        let drawn = PickerText.rowTexts(page, columns: 80, rows: Self.rows)
        #expect(drawn[2].contains(WindowPicker.noMatch))
        #expect(drawn[3].contains(WindowPicker.launchLabel))
        #expect(picker.handle(.choose, terminalRows: Self.rows) == .openLaunchList)
    }
}
