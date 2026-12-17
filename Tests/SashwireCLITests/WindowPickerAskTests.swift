import SashwireCore
import Testing

@testable import SashwireCLI

@Suite("Window picker: asking before bringing a window here", .timeLimit(.minutes(1)))
struct WindowPickerAskTests {
    private static let rows = 24

    // Notes' window 7, Groceries, in the Dock.
    private static let docked = AppFixtures.notes(7, "Groceries", at: .dock)

    // Safari, then Notes, in this order: row 2 is Safari and row 3 Notes,
    // which `.move(1)` selects.
    private static let listing = [AppFixtures.safari, docked]

    // The two windows, as `listing` lists them.
    private static let dockedWindow = ResolvedWindow(app: docked, window: docked.windows[0])
    private static let safariWindow = ResolvedWindow(
        app: AppFixtures.safari, window: AppFixtures.safari.windows[0])

    // Each place's ask, as the Global Constraints word it.
    private static let askTexts: [WindowPlace: String] = [
        .dock: "Brings this window out of the Dock on the Mac.",
        .hiddenApp: "Unhides the app on the Mac: all its windows show.",
        .otherSpace: "Switches the Mac's screen to another Space.",
    ]

    // A picker that listed `listing`, with Notes' row selected.
    private static func onDocked() -> WindowPicker {
        var picker = WindowPicker()
        picker.listed(listing)
        _ = picker.handle(.move(1), terminalRows: rows)
        return picker
    }

    // A picker asking about window 7, after Enter on its row.
    private static func asking() -> WindowPicker {
        var picker = onDocked()
        _ = picker.handle(.choose, terminalRows: rows)
        return picker
    }

    @Test("Enter on a tagged row asks in the header and shows nothing")
    func enterAsks() {
        var picker = Self.onDocked()

        #expect(picker.handle(.choose, terminalRows: Self.rows) == .redraw)
        #expect(picker.asking == Self.dockedWindow)
        #expect(picker.page(terminalRows: Self.rows).notice == PlaceText.ask(.dock))
    }

    @Test("Enter again shows the asked window, with the person's agreement")
    func enterAgainBringsHere() {
        var picker = Self.asking()

        #expect(picker.handle(.choose, terminalRows: Self.rows) == .bringHere(Self.dockedWindow))
        #expect(picker.asking == nil)
    }

    @Test("Esc closes the ask and shows nothing; the next Enter asks again")
    func escapeCloses() {
        var picker = Self.asking()

        #expect(picker.handle(.back, terminalRows: Self.rows) == .redraw)
        #expect(picker.asking == nil)
        #expect(picker.page(terminalRows: Self.rows).notice == nil)
        #expect(picker.handle(.choose, terminalRows: Self.rows) == .redraw)
        #expect(picker.asking == Self.dockedWindow)
    }

    @Test(
        "any other command closes the ask and does what it does",
        arguments: [PickerCommand.move(-1), .type("x")])
    func otherCommandCloses(command: PickerCommand) {
        var picker = Self.asking()
        var neverAsked = Self.onDocked()

        #expect(picker.handle(command, terminalRows: Self.rows) == .redraw)
        _ = neverAsked.handle(command, terminalRows: Self.rows)
        #expect(picker.asking == nil)
        #expect(picker.page(terminalRows: Self.rows).notice != PlaceText.ask(.dock))
        #expect(picker.page(terminalRows: Self.rows) == neverAsked.page(terminalRows: Self.rows))
    }

    @Test("a click on the asked row shows it; a click on another row closes the ask")
    func clicks() {
        // Row 0 is the header, row 1 the filter, row 2 Safari, row 3 Notes.
        var picker = Self.asking()
        #expect(
            picker.handle(.click(row: 3), terminalRows: Self.rows) == .bringHere(Self.dockedWindow))

        #expect(picker.handle(.choose, terminalRows: Self.rows) == .redraw)
        #expect(picker.handle(.click(row: 2), terminalRows: Self.rows) == .show(Self.safariWindow))
        #expect(picker.asking == nil)

        // With no ask open, a click on a tagged row asks.
        #expect(picker.handle(.click(row: 3), terminalRows: Self.rows) == .redraw)
        #expect(picker.asking == Self.dockedWindow)
    }

    @Test("a row on screen shows at once")
    func onScreenShows() {
        var picker = WindowPicker()
        picker.listed(Self.listing)

        #expect(picker.handle(.choose, terminalRows: Self.rows) == .show(Self.safariWindow))
        #expect(picker.asking == nil)
    }

    @Test("Esc back to a window now in the Dock asks first, then Enter shows it")
    func escapeBackAsks() {
        var picker = WindowPicker()
        let onScreen = AppFixtures.notes(7, "Groceries")
        picker.returnWindow = ResolvedWindow(app: onScreen, window: onScreen.windows[0])
        // Relists the window to go back to, in the Dock.
        picker.listed(Self.listing)

        #expect(picker.handle(.back, terminalRows: Self.rows) == .redraw)
        #expect(picker.page(terminalRows: Self.rows).notice == PlaceText.ask(.dock))
        // The ask's row is the one highlighted, so Enter shows what it shows.
        #expect(picker.list.selected == .window(Self.dockedWindow))
        #expect(picker.handle(.choose, terminalRows: Self.rows) == .bringHere(Self.dockedWindow))
    }

    @Test(
        "Esc back to a tagged window the filter hides opens no ask and leaves the picker as it is")
    func escapeBackHiddenByFilter() {
        var picker = WindowPicker()
        picker.returnWindow = Self.dockedWindow
        picker.listed(Self.listing)
        _ = picker.handle(.type("saf"), terminalRows: Self.rows)

        #expect(picker.handle(.back, terminalRows: Self.rows) == .redraw)
        #expect(picker.asking == nil)
        #expect(picker.list.query == "saf")
        #expect(picker.list.selected == .window(Self.safariWindow))
    }

    @Test("a list that leaves the asked row out of the filter closes the ask")
    func askEndsUnderFilter() {
        var picker = WindowPicker()
        picker.listed(Self.listing)
        _ = picker.handle(.type("gro"), terminalRows: Self.rows)
        #expect(picker.handle(.choose, terminalRows: Self.rows) == .redraw)
        #expect(picker.asking == Self.dockedWindow)

        // Renamed: the filter no longer keeps window 7's row.
        picker.listed([AppFixtures.safari, AppFixtures.notes(7, "Recipes", at: .dock)])

        #expect(picker.asking == nil)
        #expect(picker.page(terminalRows: Self.rows).notice == nil)
        #expect(picker.handle(.choose, terminalRows: Self.rows) == .openLaunchList)
    }

    // Review Focus 1.
    @Test(
        "Esc back before the list arrives shows without agreement; only the ask's confirmation agrees"
    )
    func escBackCarriesNoAgreement() {
        var picker = WindowPicker()
        let onScreen = AppFixtures.notes(7, "Groceries")
        let returnWindow = ResolvedWindow(app: onScreen, window: onScreen.windows[0])
        picker.returnWindow = returnWindow

        // Not `.bringHere`: the app decides.
        #expect(picker.handle(.back, terminalRows: Self.rows) == .show(returnWindow))

        picker.listed(Self.listing)
        _ = picker.handle(.move(1), terminalRows: Self.rows)
        #expect(picker.handle(.choose, terminalRows: Self.rows) == .redraw)
        #expect(picker.handle(.choose, terminalRows: Self.rows) == .bringHere(Self.dockedWindow))
    }

    // Review Focus 2.
    @Test("a list arriving during the ask keeps it on the same window")
    func askSurvivesRelist() {
        var picker = Self.asking()

        picker.listed([AppFixtures.notes(9, "New", at: .dock), AppFixtures.safari, Self.docked])

        #expect(picker.list.selected == .window(Self.dockedWindow))
        #expect(picker.handle(.choose, terminalRows: Self.rows) == .bringHere(Self.dockedWindow))
    }

    // Review Focus 2.
    @Test("a list that changes the asked window's place changes the ask's text")
    func askFollowsPlace() {
        var picker = Self.asking()
        let hidden = AppFixtures.notes(7, "Groceries", at: .hiddenApp)

        picker.listed([AppFixtures.safari, hidden])

        #expect(picker.page(terminalRows: Self.rows).notice == PlaceText.ask(.hiddenApp))
        #expect(
            picker.handle(.choose, terminalRows: Self.rows)
                == .bringHere(ResolvedWindow(app: hidden, window: hidden.windows[0])))
    }

    @Test("the ask ends when its window leaves the list or comes on screen")
    func askEnds() {
        var gone = Self.asking()
        gone.listed([AppFixtures.safari])
        #expect(gone.asking == nil)
        #expect(gone.page(terminalRows: Self.rows).notice == nil)

        var onScreen = Self.asking()
        onScreen.listed([AppFixtures.safari, AppFixtures.notes(7, "Groceries")])
        #expect(onScreen.asking == nil)
        #expect(onScreen.page(terminalRows: Self.rows).notice == nil)
    }

    @Test("a notice from the session closes the ask")
    func noticeCloses() {
        var picker = Self.asking()

        picker.note(PickerNotice(text: "x"))

        #expect(picker.asking == nil)
        #expect(picker.page(terminalRows: Self.rows).notice == PickerNotice(text: "x"))
    }

    @Test("a refused list closes the ask")
    func refusalCloses() {
        var picker = Self.asking()

        picker.refused("Screen Recording is off.")

        #expect(picker.asking == nil)
        #expect(picker.page(terminalRows: Self.rows).notice == nil)
    }

    @Test("each place has its ask", arguments: WindowPlace.allCases)
    func asks(place: WindowPlace) {
        let ask = PlaceText.ask(place)

        #expect(ask.suffix == " Enter: show · Esc: back")
        #expect(ask.text == Self.askTexts[place])
        #expect(CellWidth.of(ask.text + ask.suffix) <= 80)
    }
}
