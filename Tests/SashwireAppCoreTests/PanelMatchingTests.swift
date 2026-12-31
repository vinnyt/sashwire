import SashwireAppCore
import SashwireCore
import SashwireTestSupport
import Testing

// Which focused window of the shared app joins the shared window's
// picture and takes its input: the app's Open or Save panel, or a sheet
// of the shared window, and a sheet hanging from either, listed among the
// app's windows (by number, or within a point where Accessibility gave no
// number) and on the shared window's display. Every other window of the
// app stays out.
@Suite("Panel matching")
struct PanelMatchingTests {
    typealias Fixtures = AppCoreFixtures

    // TextEdit's shared document window, number 42, on the main display.
    static let sharedFrame = Fixtures.document
    static let shared = TargetWindow(windowID: 42, frame: sharedFrame, title: "Untitled")
    static let sharedSummary = WindowSummary(frame: sharedFrame, title: "Untitled", windowID: 42)

    // Its Open panel (77), its Export as PDF sheet hanging below it (78),
    // and a "Replace?" alert hanging from a sheet or panel (79).
    static let openPanel = Fixtures.openPanel
    static let sheet = Fixtures.rect(190, 128, 700, 500)
    static let alert = Fixtures.rect(340, 150, 420, 160)

    // Another document of the same app (43).
    static let otherDocument = WindowSummary(
        frame: Fixtures.rect(400, 300, 800, 500), title: "Notes", windowID: 43)

    // The app's About panel (44), a dialog with no identifier.
    static let aboutPanel = WindowSummary(
        frame: Fixtures.rect(500, 250, 300, 200), title: "About", windowID: 44)

    // The main display, and one to its right.
    static let displays = [Fixtures.main.frame, Fixtures.right.frame]

    // The app's on-screen windows unless a test says.
    static let listed = [
        listing(42, sharedFrame), listing(77, openPanel), listing(78, sheet),
        listing(79, alert), listing(43, otherDocument.frame), listing(44, aboutPanel.frame),
    ]

    @Test(
        "the app's Open or Save panel with the app's focus joins as a panel",
        arguments: ["open-panel", "save-panel"])
    func openOrSavePanelMatches(identifier: String) {
        let match = Self.match(.value(Self.panel(identifier: identifier)))

        #expect(match == PanelMatch(kind: .panel, frames: [Self.openPanel], windowIDs: [77]))
    }

    @Test("a sheet of the shared window with the app's focus joins as a sheet")
    func sheetMatches() {
        let match = Self.match(.value(Self.sheetWindow()))

        #expect(match == PanelMatch(kind: .sheet, frames: [Self.sheet], windowIDs: [78]))
    }

    // macOS runs both in the process of its Open and Save panels, so
    // neither takes input sent to the app.
    @Test("a Save sheet, and a sheet hanging from it, are the panel service's")
    func saveSheetHost() {
        let save = Self.window(
            Self.sheet, role: "AXSheet", identifier: "save-panel", number: 78,
            parent: Self.sharedWindow())
        let alert = Self.window(Self.alert, role: "AXSheet", parent: save)

        #expect(Self.match(.value(save))?.host == .panelService)
        #expect(Self.match(.value(alert))?.host == .panelService)
        #expect(Self.match(.value(Self.sheetWindow()))?.host == .app)
    }

    @Test("a sheet on a sheet of the shared window joins with the sheet it hangs from")
    func sheetOnSheetMatches() {
        let alert = Self.window(Self.alert, role: "AXSheet", parent: Self.sheetWindow())

        let match = Self.match(.value(alert))

        #expect(
            match
                == PanelMatch(kind: .sheet, frames: [Self.alert, Self.sheet], windowIDs: [79, 78]))
    }

    @Test("a sheet on the Open or Save panel joins with the panel")
    func sheetOnPanelMatches() {
        let alert = Self.window(Self.alert, role: "AXSheet", parent: Self.panel())

        let match = Self.match(.value(alert))

        #expect(
            match
                == PanelMatch(
                    kind: .panel, frames: [Self.alert, Self.openPanel], windowIDs: [79, 77]))
    }

    @Test("sheets hanging more than three deep don't join")
    func deepSheetsStayOut() {
        let second = Self.window(Self.alert, role: "AXSheet", parent: Self.sheetWindow())
        let third = Self.window(Self.alert, role: "AXSheet", parent: second)
        let fourth = Self.window(Self.alert, role: "AXSheet", parent: third)

        #expect(Self.match(.value(third)) != nil)
        #expect(Self.match(.value(fourth)) == nil)
    }

    @Test(
        "a panel with no known number, listed up to a point off, still matches",
        arguments: [1.0, -1.0, 0.5]
    )
    func pointOffMatches(offset: Double) {
        let listed = Fixtures.rect(300 + offset, 150 - offset, 586 + offset, 488 - offset)

        let match = Self.match(
            .value(Self.panel(number: nil)),
            listed: [Self.listing(42, Self.sharedFrame), Self.listing(90, listed)])

        #expect(match == PanelMatch(kind: .panel, frames: [Self.openPanel], windowIDs: [nil]))
    }

    @Test(
        "a panel with no known number, listed two points off, doesn't match",
        arguments: [
            Fixtures.rect(302, 150, 586, 488), Fixtures.rect(300, 148, 586, 488),
            Fixtures.rect(300, 150, 588, 488), Fixtures.rect(300, 150, 586, 486),
        ]
    )
    func twoPointsOffDoesNot(listed: Rect) {
        let listing = [Self.listing(42, Self.sharedFrame), Self.listing(77, listed)]

        #expect(Self.match(.value(Self.panel(number: nil)), listed: listing) == nil)
    }

    // Accessibility's frame and the window server's can differ while the
    // panel moves; the number can't.
    @Test("a panel is found in the window list by its number, wherever it is listed")
    func listedByNumber() {
        let moved = Self.listing(77, Fixtures.rect(340, 190, 586, 488))

        let match = Self.match(
            .value(Self.panel()), listed: [Self.listing(42, Self.sharedFrame), moved])

        #expect(match == PanelMatch(kind: .panel, frames: [Self.openPanel], windowIDs: [77]))
    }

    @Test("a panel whose number isn't listed stays out, even with its frame listed")
    func otherNumberStaysOut() {
        let listing = [Self.listing(42, Self.sharedFrame), Self.listing(90, Self.openPanel)]

        #expect(Self.match(.value(Self.panel()), listed: listing) == nil)
    }

    @Test("a sheet hanging from a panel that isn't listed doesn't match")
    func unlistedParentStaysOut() {
        let alert = Self.window(Self.alert, role: "AXSheet", parent: Self.panel())
        let listing = [Self.listing(42, Self.sharedFrame), Self.listing(79, Self.alert)]

        #expect(Self.match(.value(alert), listed: listing) == nil)
    }

    @Test("another window of the app with the app's focus stays out", arguments: otherRows)
    func otherWindowsStayOut(row: OtherWindowRow) {
        #expect(Self.match(.value(row.window)) == nil)
    }

    @Test("a panel mostly on another display stays out")
    func otherDisplayStaysOut() {
        let elsewhere = Fixtures.rect(1600, 100, 586, 488)

        let match = Self.match(
            .value(Self.panel(at: elsewhere)),
            listed: [Self.listing(42, Self.sharedFrame), Self.listing(77, elsewhere)])

        #expect(match == nil)
    }

    // A panel another process draws isn't in the app's window list, and
    // the app's capture has none of its pixels.
    @Test("a panel missing from the app's window list stays out")
    func unlistedStaysOut() {
        #expect(
            Self.match(.value(Self.panel()), listed: [Self.listing(42, Self.sharedFrame)]) == nil)
    }

    @Test("nothing joins the picture once the panel closes", arguments: closedRows)
    func closedPanelUnmatched(row: ClosedRow) {
        #expect(Self.match(row.focused) == nil)
    }

    @Test("a shared window whose frame can't be read has no panel")
    func unknownSharedFrame() {
        let shared = TargetWindow(windowID: 42, frame: nil, title: "Untitled")

        #expect(Self.match(.value(Self.panel()), shared: shared) == nil)
    }

    // Most reads find the shared window focused: they stop at its summary.
    @Test("with the shared window focused, nothing past its summary is read")
    func sharedFocusedReadsLittle() {
        let log = FocusReadLog()
        let focused = FakeAXWindow(summary: Self.sharedSummary, role: "AXWindow", log: log)

        _ = PanelMatching.match(Self.reads(.value(focused), log: log))

        #expect(log.recorded == [.shared, .focusedWindow, .summary])
    }

    @Test("another document's role is read, but not the window list or the displays")
    func otherDocumentReadsNoList() {
        let log = FocusReadLog()
        let focused = FakeAXWindow(summary: Self.otherDocument, role: "AXWindow", log: log)

        _ = PanelMatching.match(Self.reads(.value(focused), log: log))

        #expect(log.recorded == [.shared, .focusedWindow, .summary, .role, .identifier])
    }

    @Test("a panel is read once each way, then checked against the list and the displays")
    func panelReadsOnce() {
        let log = FocusReadLog()
        let focused = Self.panel(log: log)

        _ = PanelMatching.match(Self.reads(.value(focused), log: log))

        #expect(
            log.recorded == [
                .shared, .focusedWindow, .summary, .role, .identifier, .appWindows, .displays,
            ])
    }

    // `focused` matched against the shared window, with `listed` as the
    // app's on-screen windows.
    static func match(
        _ focused: AXRead<FakeAXWindow>, listed: [ScreenWindow] = listed,
        shared: TargetWindow = shared
    ) -> PanelMatch? {
        PanelMatching.match(Self.reads(focused, listed: listed, shared: shared))
    }

    // Reads of the main display's app 100, frontmost by default.
    static func reads(
        _ focused: AXRead<FakeAXWindow>, frontmost: AXRead<Int32> = .value(100),
        listed: [ScreenWindow] = listed, shared: TargetWindow = shared,
        log: FocusReadLog = FocusReadLog()
    ) -> FakeFocusReads {
        FakeFocusReads(
            frontmost: frontmost, shared: shared, focused: focused, appWindows: listed,
            displays: displays, log: log)
    }

    // The Open panel, number 77 unless `number` says, at `frame`.
    static func panel(
        at frame: Rect = openPanel, identifier: String = "open-panel", number: UInt32? = 77,
        log: FocusReadLog = FocusReadLog()
    ) -> FakeAXWindow {
        FakeAXWindow(
            summary: WindowSummary(frame: frame, title: "Open", windowID: number),
            role: "AXWindow", identifier: identifier, log: log)
    }

    // The Export as PDF sheet of the shared window, number 78.
    static func sheetWindow() -> FakeAXWindow {
        window(sheet, role: "AXSheet", number: 78, parent: sharedWindow())
    }

    // Window `number` of app 100 at `frame` in the window server's list.
    static func listing(_ number: UInt32, _ frame: Rect) -> ScreenWindow {
        ScreenWindow(windowID: number, frame: frame, ownerPID: 100, layer: 0)
    }

    // The shared window as Accessibility reports it.
    static func sharedWindow() -> FakeAXWindow {
        FakeAXWindow(summary: sharedSummary, role: "AXWindow")
    }

    // An untitled window at `frame`, number 79 unless `number` says.
    static func window(
        _ frame: Rect, role: String?, identifier: String? = nil, number: UInt32 = 79,
        parent: FakeAXWindow? = nil
    ) -> FakeAXWindow {
        FakeAXWindow(
            summary: WindowSummary(frame: frame, title: nil, windowID: number), role: role,
            identifier: identifier, parent: parent)
    }
}

// A focused window of the app that must stay out of the picture.
struct OtherWindowRow: Sendable, CustomTestStringConvertible {
    let testDescription: String
    let window: FakeAXWindow
}

// What Accessibility reports once the panel has closed.
struct ClosedRow: Sendable, CustomTestStringConvertible {
    let testDescription: String
    let focused: AXRead<FakeAXWindow>
}

extension PanelMatchingTests {
    static let otherRows: [OtherWindowRow] = [
        OtherWindowRow(
            testDescription: "another document",
            window: other(Self.otherDocument, role: "AXWindow")),
        OtherWindowRow(
            testDescription: "an About panel, a dialog with no identifier",
            window: other(Self.aboutPanel, role: "AXWindow")),
        OtherWindowRow(
            testDescription: "a settings window built as a panel",
            window: other(Self.otherDocument, role: "AXWindow", identifier: "settings")),
        OtherWindowRow(
            testDescription: "an app-modal alert for another document",
            window: other(Self.otherDocument, role: "AXWindow", identifier: "alert")),
        OtherWindowRow(
            testDescription: "an Open panel whose role isn't a window",
            window: other(Self.otherDocument, role: nil, identifier: "open-panel")),
        OtherWindowRow(
            testDescription: "a sheet of another document",
            window: window(
                Self.sheet, role: "AXSheet",
                parent: other(Self.otherDocument, role: "AXWindow"))),
        OtherWindowRow(
            testDescription: "a sheet on a sheet of another document",
            window: window(
                Self.alert, role: "AXSheet",
                parent: window(
                    Self.sheet, role: "AXSheet",
                    parent: other(Self.otherDocument, role: "AXWindow")))),
        OtherWindowRow(
            testDescription: "a sheet whose parent can't be read",
            window: window(Self.sheet, role: "AXSheet")),
        OtherWindowRow(
            testDescription: "a sheet whose parent's frame can't be read",
            window: window(
                Self.sheet, role: "AXSheet", parent: FakeAXWindow(summary: nil, role: "AXWindow")
            )),
    ]

    static let closedRows: [ClosedRow] = [
        ClosedRow(
            testDescription: "the shared window has the focus again",
            focused: .value(sharedWindow())),
        ClosedRow(
            testDescription: "the shared window, an Open panel itself, has the focus",
            focused: .value(
                FakeAXWindow(
                    summary: Self.sharedSummary, role: "AXWindow", identifier: "open-panel"))),
        ClosedRow(testDescription: "no window has the focus", focused: .noValue),
        ClosedRow(testDescription: "the focused window can't be read", focused: .failed),
        ClosedRow(
            testDescription: "the focused window's frame can't be read",
            focused: .value(FakeAXWindow(summary: nil, role: "AXWindow"))),
    ]

    // `summary` as a focused window of the app.
    static func other(_ summary: WindowSummary, role: String?, identifier: String? = nil)
        -> FakeAXWindow
    {
        FakeAXWindow(summary: summary, role: role, identifier: identifier)
    }
}
