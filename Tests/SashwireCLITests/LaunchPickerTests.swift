import SashwireCore
import Testing

@testable import SashwireCLI

@Suite("Launch picker", .timeLimit(.minutes(1)))
struct LaunchPickerTests {
    private static let rows = 24

    // Messages Sashwire.app could refuse the list or a launch with.
    private static let refusal = "Screen Recording is off."
    private static let failure = "Sashwire.app couldn't start Xcode."

    // How the page shows `failure`: plain text, with no suffix.
    private static let failureNotice = PickerNotice(text: failure)

    // Notes, then two copies of Xcode in /Applications that share a name.
    private static let notes = InstalledApp(
        bundleID: "com.apple.Notes", name: "Notes", folder: .system, fileName: "Notes.app")
    private static let xcode = InstalledApp(
        bundleID: "com.apple.dt.Xcode", name: "Xcode", folder: .applications,
        fileName: "Xcode.app")
    private static let xcodeBeta = InstalledApp(
        bundleID: "com.apple.dt.Xcode", name: "Xcode", folder: .applications,
        fileName: "Xcode-beta.app")
    private static let apps = [notes, xcode, xcodeBeta]

    // The lines of `apps` before anything starts.
    private static let lines = [
        PickerLine(primary: "Notes", secondary: "", style: .plain),
        PickerLine(
            primary: "Xcode", secondary: LaunchPicker.detail("Xcode.app", .applications),
            style: .dimDetail),
        PickerLine(
            primary: "Xcode", secondary: LaunchPicker.detail("Xcode-beta.app", .applications),
            style: .dimDetail),
    ]

    // A picker that has listed `apps`.
    private static func listed(_ apps: [InstalledApp] = apps) -> LaunchPicker {
        var picker = LaunchPicker()
        picker.listed(apps)
        return picker
    }

    @Test("Reading apps… shows until the list arrives; a refusal replaces the rows")
    func readingAndRefusal() {
        var picker = LaunchPicker()
        var page = picker.page(terminalRows: Self.rows)
        #expect(page.title == LaunchPicker.title && page.footer == LaunchPicker.footer)
        #expect(page.banner == LaunchPicker.reading && page.lines.isEmpty)
        #expect(page.selected == nil && page.counts.isEmpty && page.query.isEmpty)
        #expect(picker.handle(.choose, terminalRows: Self.rows) == .redraw)

        picker.refused(Self.refusal)
        page = picker.page(terminalRows: Self.rows)
        #expect(picker.status == .refused(Self.refusal))
        #expect(page.refusal == Self.refusal && page.banner == nil)
        #expect(page.lines.isEmpty && page.counts.isEmpty)
        #expect(picker.handle(.choose, terminalRows: Self.rows) == .redraw)

        picker.listed(Self.apps)
        page = picker.page(terminalRows: Self.rows)
        #expect(picker.status == .listed)
        #expect(page.banner == nil && page.lines == Self.lines && page.selected == 0)
        #expect(page.counts == LaunchPicker.counts(3))
    }

    @Test("duplicate names show file name and folder")
    func duplicates() {
        // Names that differ only in case are the same name.
        let shouty = InstalledApp(
            bundleID: "com.example.notes", name: "NOTES", folder: .home, fileName: "Shouty.app")
        var picker = Self.listed([Self.notes, Self.xcode, Self.xcodeBeta, shouty])

        #expect(
            picker.page(terminalRows: Self.rows).lines == [
                PickerLine(
                    primary: "Notes", secondary: LaunchPicker.detail("Notes.app", .system),
                    style: .dimDetail),
                Self.lines[1],
                Self.lines[2],
                PickerLine(
                    primary: "NOTES", secondary: LaunchPicker.detail("Shouty.app", .home),
                    style: .dimDetail),
            ])
        #expect(LaunchPicker.detail("Xcode.app", .applications) == "Xcode.app · /Applications")
        #expect(LaunchPicker.detail("Shouty.app", .home) == "Shouty.app · ~/Applications")
    }

    @Test("Enter starts the app and the row says so")
    func enterStarts() {
        var picker = Self.listed()
        _ = picker.handle(.move(1), terminalRows: Self.rows)
        #expect(picker.startingTarget == nil)

        #expect(picker.handle(.choose, terminalRows: Self.rows) == .start(Self.xcode))
        #expect(picker.status == .starting(Self.xcode))
        #expect(picker.startingTarget == Self.xcode.target)
        let page = picker.page(terminalRows: Self.rows)
        #expect(page.lines[1].primary == LaunchPicker.starting("Xcode"))
        #expect(page.lines[1].secondary == Self.lines[1].secondary)
        #expect(page.lines[2] == Self.lines[2] && page.lines[0] == Self.lines[0])
        #expect(page.counts == LaunchPicker.counts(3))
        #expect(page.banner == LaunchPicker.starting("Xcode"))
        #expect(LaunchPicker.starting("Notes") == "Starting Notes…")

        // While it starts, Enter does nothing on any row.
        #expect(picker.handle(.choose, terminalRows: Self.rows) == .redraw)
        _ = picker.handle(.move(1), terminalRows: Self.rows)
        #expect(picker.handle(.choose, terminalRows: Self.rows) == .redraw)
        #expect(picker.status == .starting(Self.xcode))
    }

    @Test("a click starts the app under it; a click off the lines does nothing")
    func clickStarts() {
        var picker = Self.listed()

        // Row 0 is the header, row 1 the filter, rows 2 to 4 the lines.
        #expect(picker.handle(.click(row: 5), terminalRows: Self.rows) == .redraw)
        #expect(picker.handle(.click(row: 0), terminalRows: Self.rows) == .redraw)
        #expect(picker.status == .listed && picker.list.selectedIndex == 0)

        #expect(picker.handle(.click(row: 4), terminalRows: Self.rows) == .start(Self.xcodeBeta))
        #expect(picker.list.selected?.app == Self.xcodeBeta)
        #expect(picker.handle(.click(row: 2), terminalRows: Self.rows) == .redraw)
        #expect(picker.status == .starting(Self.xcodeBeta))
    }

    @Test("Esc goes back, also while starting")
    func escapeBack() {
        var picker = LaunchPicker()
        #expect(picker.handle(.back, terminalRows: Self.rows) == .back)

        picker.listed(Self.apps)
        #expect(picker.handle(.back, terminalRows: Self.rows) == .back)

        _ = picker.handle(.choose, terminalRows: Self.rows)
        #expect(picker.handle(.back, terminalRows: Self.rows) == .back)
        #expect(picker.handle(.quit, terminalRows: Self.rows) == .quit)
        #expect(picker.handle(.help, terminalRows: Self.rows) == .help)
    }

    @Test("a failure shows in the header and the list stays")
    func failureNotice() {
        var picker = Self.listed()
        _ = picker.handle(.move(1), terminalRows: Self.rows)
        _ = picker.handle(.choose, terminalRows: Self.rows)

        picker.failed(Self.failure)

        #expect(picker.status == .listed && picker.startingTarget == nil)
        var page = picker.page(terminalRows: Self.rows)
        #expect(page.notice == Self.failureNotice)
        #expect(page.lines == Self.lines && page.selected == 1)

        // The next key clears it, and Enter starts again.
        _ = picker.handle(.move(1), terminalRows: Self.rows)
        page = picker.page(terminalRows: Self.rows)
        #expect(page.notice == nil && page.selected == 2)
        #expect(picker.handle(.choose, terminalRows: Self.rows) == .start(Self.xcodeBeta))
        picker.failed(Self.failure)

        // A failure with nothing starting is only a notice.
        _ = picker.handle(.first, terminalRows: Self.rows)
        picker.failed(Self.failure)
        #expect(picker.status == .listed && picker.notice == Self.failure)
        #expect(picker.list.selectedIndex == 0)
    }
}

extension LaunchPickerTests {
    @Test("the filter keeps apps by name or file name, and the counts follow it")
    func filterAndCounts() {
        #expect(LaunchPicker.counts(1) == "1 app")
        #expect(LaunchPicker.counts(12) == "12 apps")

        var picker = Self.listed()
        _ = picker.handle(.type("BETA"), terminalRows: Self.rows)
        var page = picker.page(terminalRows: Self.rows)
        #expect(page.query == "BETA" && page.lines == [Self.lines[2]])
        #expect(page.counts == LaunchPicker.counts(1))

        _ = picker.handle(.clearQuery, terminalRows: Self.rows)
        _ = picker.handle(.type("notex"), terminalRows: Self.rows)
        page = picker.page(terminalRows: Self.rows)
        #expect(page.banner == LaunchPicker.noMatch && page.lines.isEmpty)
        #expect(page.counts == LaunchPicker.counts(0) && page.selected == nil)
        #expect(picker.handle(.choose, terminalRows: Self.rows) == .redraw)
        #expect(picker.status == .listed)

        _ = picker.handle(.deleteBackward, terminalRows: Self.rows)
        page = picker.page(terminalRows: Self.rows)
        #expect(page.query == "note" && page.lines == [Self.lines[0]] && page.banner == nil)
    }

    @Test("while an app starts, the banner says so, whatever the filter keeps")
    func startingBanner() {
        var picker = Self.listed()
        _ = picker.handle(.choose, terminalRows: Self.rows)

        // A filter that hides Notes' row, then one that keeps no row.
        _ = picker.handle(.type("xcode"), terminalRows: Self.rows)
        let hidden = picker.page(terminalRows: Self.rows)
        _ = picker.handle(.type("z"), terminalRows: Self.rows)
        let none = picker.page(terminalRows: Self.rows)
        picker.failed(Self.failure)
        let failed = picker.page(terminalRows: Self.rows)

        #expect(hidden.banner == LaunchPicker.starting("Notes"))
        #expect(hidden.lines == [Self.lines[1], Self.lines[2]])
        #expect(none.banner == LaunchPicker.starting("Notes") && none.lines.isEmpty)
        // Once the start ended, the banner is the list's again.
        #expect(failed.banner == LaunchPicker.noMatch)
    }

    @Test("a row's key is the bundle it starts")
    func rowKeys() {
        let rows = AppRow.rows(Self.apps)

        #expect(rows.map(\.key) == Self.apps.map(\.target))
        #expect(rows.map(\.isDuplicate) == [false, true, true])
        #expect(rows.map { $0.matches("xcode.APP") } == [false, true, false])
    }

    @Test("Page Up and Page Down move by the visible rows; Home and End go to the ends")
    func pageMoves() {
        let many = (1...20).map {
            InstalledApp(
                bundleID: "com.example.app\($0)", name: "App \($0)", folder: .applications,
                fileName: "App \($0).app")
        }
        var picker = Self.listed(many)
        let rows = 10
        let visible = PickerText.listRows(terminalRows: rows, banner: false)

        _ = picker.handle(.pageDown, terminalRows: rows)
        #expect(picker.list.selectedIndex == visible)
        _ = picker.handle(.pageDown, terminalRows: rows)
        _ = picker.handle(.pageDown, terminalRows: rows)
        #expect(picker.list.selectedIndex == 19)
        _ = picker.handle(.pageUp, terminalRows: rows)
        #expect(picker.list.selectedIndex == 19 - visible)
        _ = picker.handle(.first, terminalRows: rows)
        #expect(picker.list.selectedIndex == 0)
        _ = picker.handle(.last, terminalRows: rows)
        #expect(picker.list.selectedIndex == 19)

        // Scrolled to the end, the first line on screen is the top one.
        let top = 20 - visible
        #expect(picker.page(terminalRows: rows).top == top)
        #expect(picker.handle(.click(row: 2), terminalRows: rows) == .start(many[top]))
    }

    @Test(
        "the notice lasts until the next key",
        arguments: [
            PickerCommand.type("a"), .deleteBackward, .clearQuery, .move(1), .pageUp, .pageDown,
            .first, .last, .choose, .click(row: 0), .back, .quit, .help,
        ]
    )
    func noticeClears(command: PickerCommand) {
        var picker = Self.listed()
        picker.failed(Self.failure)
        #expect(picker.page(terminalRows: Self.rows).notice == Self.failureNotice)

        _ = picker.handle(command, terminalRows: Self.rows)

        #expect(picker.notice == nil)
        #expect(picker.page(terminalRows: Self.rows).notice == nil)
    }
}
