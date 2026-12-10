import SashwireCore
import Testing

@testable import SashwireAppCore

// Where a press may land, from the window the window server's own hit
// test finds at it (`WindowFocusing.window(at:)`), which passes through
// the Dock's and the pointer's windows and a fixed-size window's
// transparent corners, and gives a resizable window its resize band: the
// shared window, a sheet or panel matched with it (by number, or by frame
// when Accessibility gave none), or another window of the app holding the
// point, only where Accessibility finds a menu of the app in a window at
// the pop-up menu level, or an element whose window, past any popover, is
// one of those. Another app's window never takes it. While the picture
// shows the Open or Save panel, the shared window is only a backdrop.
@Suite("Focus report")
struct FocusReportTests {
    typealias Fixtures = AppCoreFixtures

    static let target = FocusTarget(pid: 100, windowID: 42)

    // The document, its sheet reaching below it, and the Open panel.
    static let window = Fixtures.document
    static let sheetFrame = Fixtures.rect(190, 128, 700, 500)
    static let panelFrame = Fixtures.rect(300, 150, 400, 300)

    static let document = ScreenWindow(windowID: 42, frame: window, ownerPID: 100, layer: 0)
    static let sheet = ScreenWindow(windowID: 78, frame: sheetFrame, ownerPID: 100, layer: 0)
    static let panel = ScreenWindow(windowID: 90, frame: panelFrame, ownerPID: 100, layer: 0)

    // A popover is a window of its own, at its parent's level, over it.
    static let popover = ScreenWindow(
        windowID: 70, frame: Fixtures.rect(400, 250, 200, 150), ownerPID: 100, layer: 0)

    static let withSheet = FocusReport(
        state: .focused,
        match: PanelMatch(kind: .sheet, frames: [sheetFrame], windowIDs: [78]))
    static let withPanel = FocusReport(
        state: .focused,
        match: PanelMatch(kind: .panel, frames: [panelFrame], windowIDs: [90]))
    static let alone = FocusReport(state: .focused, match: nil)

    // What Accessibility finds in window `windowID` at `frame`.
    static func inWindow(_ windowID: UInt32?, _ frame: Rect = window) -> ElementHit {
        .window(WindowSummary(frame: frame, title: nil, windowID: windowID))
    }

    // Where `report` lets a press at `point` on `window` land while the
    // picture shows `content` and leaves out `leftOut`, Accessibility
    // finding `element` there; and whether Accessibility was asked.
    static func area(
        _ report: FocusReport, at point: Point = Point(x: 500, y: 300), on window: ScreenWindow?,
        showing content: PictureContent = .window, leftOut: [UInt32] = [],
        element: ElementHit? = nil
    ) async -> (area: RoundedFrame?, asked: Bool) {
        var asked = false
        let area = await report.pressArea(
            of: WindowHit(point: point, window: window), showing: content, leftOut: leftOut,
            target: target
        ) {
            asked = true
            return element
        }
        return (area, asked)
    }

    @Test("a press on the shared window lands on it, without asking Accessibility")
    func onWindow() async {
        let found = await Self.area(Self.withSheet, on: Self.document)

        #expect(found.area == RoundedFrame(frame: Self.window, cornerRadius: 0))
        #expect(!found.asked)
    }

    @Test("a press on the sheet lands on it, its corners rounded for drags")
    func onSheet() async {
        let found = await Self.area(Self.withSheet, on: Self.sheet)

        #expect(found.area == RoundedFrame(frame: Self.sheetFrame, cornerRadius: 26))
        #expect(!found.asked)
    }

    @Test("a sheet whose number Accessibility didn't give is found by its frame")
    func sheetByFrame() async {
        let report = FocusReport(
            state: .focused, match: PanelMatch(kind: .sheet, frames: [Self.sheetFrame]))
        let moved = ScreenWindow(
            windowID: 78, frame: Fixtures.rect(190.5, 128, 700, 500), ownerPID: 100, layer: 0)

        let found = await Self.area(report, on: moved)

        #expect(found.area == RoundedFrame(frame: moved.frame, cornerRadius: 26))
    }

    // Levels 20 and up: the visible Dock, a notification banner, the menu
    // bar's status items, another app's menu (101), a screen saver.
    @Test(
        "another app's window there takes no press, whatever its level",
        arguments: [0, 3, 19, 20, 24, 25, 101, 1000])
    func otherApp(layer: Int) async {
        let other = ScreenWindow(
            windowID: 61, frame: Fixtures.rect(400, 150, 300, 200), ownerPID: 200, layer: layer)

        let found = await Self.area(Self.alone, on: other, element: Self.inWindow(42))

        #expect(found.area == nil)
        #expect(!found.asked)
    }

    // The window server passes a press on a fixed-size window's
    // transparent corner through, as it does where a sheet or panel was
    // once it closed.
    @Test("a press the window server sends to the desktop or past a corner takes nothing")
    func desktop() async {
        let desktop = ScreenWindow(
            windowID: 1, frame: Fixtures.rect(0, 0, 1440, 900), ownerPID: 300, layer: -20)

        let found = await Self.area(Self.withSheet, on: desktop)

        #expect(found.area == nil)
    }

    @Test("a press on no window takes nothing")
    func nothingThere() async {
        let found = await Self.area(Self.withSheet, on: nil)

        #expect(found.area == nil)
        #expect(!found.asked)
    }

    // A resizable window's corners and a band about 4 pt outside its
    // edges are its resize area: the window server sends a press there to
    // it, outside its frame.
    @Test("a press in the shared window's or a sheet's resize band, just outside, lands on it")
    func resizeBandLands() async {
        let onWindow = await Self.area(Self.alone, at: Point(x: 97, y: 300), on: Self.document)
        let onSheet = await Self.area(Self.withSheet, at: Point(x: 187, y: 600), on: Self.sheet)

        #expect(onWindow.area == RoundedFrame(frame: Self.window, cornerRadius: 0))
        #expect(onSheet.area == RoundedFrame(frame: Self.sheetFrame, cornerRadius: 26))
    }

    // Just outside the left edge of another window of the app (another
    // document, the Fonts panel) lying over the shared window: the window
    // server gives that window, Accessibility the shared window beneath.
    @Test("a press in another window's resize band takes nothing, whatever Accessibility finds")
    func otherResizeBand() async {
        let other = ScreenWindow(
            windowID: 43, frame: Fixtures.rect(600, 250, 300, 200), ownerPID: 100, layer: 0)

        let found = await Self.area(
            Self.alone, at: Point(x: 597, y: 300), on: other, element: Self.inWindow(42))

        #expect(found.area == nil)
        #expect(!found.asked)
    }

    @Test("a popover of the shared window takes the press, kept on the popover")
    func popoverTakes() async {
        let found = await Self.area(Self.alone, on: Self.popover, element: Self.inWindow(42))

        #expect(found.area == RoundedFrame(frame: Self.popover.frame, cornerRadius: 0))
        #expect(found.asked)
    }

    // A widened picture leaves out a window reaching past the window and
    // its sheets; the panel picture, every window of the app below the
    // menu level but the panel's.
    @Test("a popover the picture leaves out takes no press, and the app isn't asked")
    func leftOutPopover() async {
        let found = await Self.area(
            Self.withSheet, on: Self.popover, leftOut: [70], element: Self.inWindow(42))

        #expect(found.area == nil)
        #expect(!found.asked)
    }

    @Test("a popover of the sheet takes the press")
    func popoverOfSheet() async {
        let found = await Self.area(
            Self.withSheet, on: Self.popover, element: Self.inWindow(78, Self.sheetFrame))

        #expect(found.area == RoundedFrame(frame: Self.popover.frame, cornerRadius: 0))
    }

    // TextEdit's Fonts panel floats at level 3; another document, or an
    // app's always-on-top window at the menu's level, is a window of its
    // own too.
    @Test(
        "another window of the app takes no press",
        arguments: [(43, 0), (60, 3), (64, 24)])
    func otherWindow(windowID: UInt32, layer: Int) async {
        let other = ScreenWindow(
            windowID: windowID, frame: Fixtures.rect(400, 250, 300, 200), ownerPID: 100,
            layer: layer)

        let found = await Self.area(Self.withSheet, on: other, element: Self.inWindow(windowID))

        #expect(found.area == nil)
        #expect(found.asked)
    }

    @Test("a menu of the app, reaching past the window, takes the press")
    func appMenu() async {
        let menu = ScreenWindow(
            windowID: 62, frame: Fixtures.rect(900, 300, 200, 300), ownerPID: 100, layer: 101)

        let found = await Self.area(
            Self.alone, at: Point(x: 1000, y: 500), on: menu, element: .menu)

        #expect(found.area == RoundedFrame(frame: menu.frame, cornerRadius: 0))
    }

    // Web content reports an element with ARIA role "menu" as `AXMenu`:
    // in another window of the app below the pop-up menu level (101),
    // where real menus are, it is no menu. Levels: a document, a floating
    // panel, the main menu's, the status bar's, just below 101.
    @Test(
        "a window of the app below the pop-up menu level takes no press, even on a menu",
        arguments: [0, 3, 24, 25, 100])
    func webMenu(layer: Int) async {
        let other = ScreenWindow(
            windowID: 43, frame: Self.popover.frame, ownerPID: 100, layer: layer)

        let found = await Self.area(Self.alone, on: other, element: .menu)

        #expect(found.area == nil)
    }

    @Test(
        "a window of the app where Accessibility gives no answer, or no number, takes nothing",
        arguments: [nil, ElementHit.window(WindowSummary(frame: window, title: nil))])
    func unanswered(element: ElementHit?) async {
        let found = await Self.area(Self.alone, on: Self.popover, element: element)

        #expect(found.area == nil)
    }

    // MARK: - Open and Save panels

    @Test("with the panel shown, a press may land on the panel")
    func panelTakes() async {
        let found = await Self.area(Self.withPanel, on: Self.panel, showing: .panel)

        #expect(found.area == RoundedFrame(frame: Self.panelFrame, cornerRadius: 26))
    }

    // The panel is drawn where the document is in the picture, but the
    // document is only a backdrop there.
    @Test("with the panel shown, a press on the window may not land")
    func windowRefusedUnderPanel() async {
        let found = await Self.area(Self.withPanel, on: Self.document, showing: .panel)

        #expect(found.area == nil)
        #expect(!found.asked)
    }

    @Test(
        "with the panel shown, a menu or popover of the panel takes the press",
        arguments: [
            (ScreenWindow(windowID: 62, frame: popover.frame, ownerPID: 100, layer: 101), .menu),
            (popover, inWindow(90, panelFrame)),
        ])
    func panelMenu(window: ScreenWindow, element: ElementHit) async {
        let found = await Self.area(Self.withPanel, on: window, showing: .panel, element: element)

        #expect(found.area == RoundedFrame(frame: window.frame, cornerRadius: 0))
    }

    @Test("with the panel shown, a popover of the window takes no press")
    func windowPopoverUnderPanel() async {
        let found = await Self.area(
            Self.withPanel, on: Self.popover, showing: .panel, element: Self.inWindow(42))

        #expect(found.area == nil)
    }

    @Test(
        "with the panel shown but closed, or a sheet focused instead, no press may land",
        arguments: [nil, PanelMatch(kind: .sheet, frames: [panelFrame], windowIDs: [90])])
    func closedPanelRefused(match: PanelMatch?) async {
        let report = FocusReport(state: .focused, match: match)

        let found = await Self.area(
            report, on: Self.panel, showing: .panel, element: Self.inWindow(90, Self.panelFrame))

        #expect(found.area == nil)
    }

    // MARK: - Rounded frames

    @Test(
        "a drag off a rounded frame is kept inside it, on its edge or its corner's arc",
        arguments: [
            (Point(x: 2000, y: 300), Point(x: 889, y: 300)),
            (Point(x: 500, y: 50), Point(x: 500, y: 128)),
            (Point(x: 500, y: 400), Point(x: 500, y: 400)),
        ])
    func clampedToFrame(point: Point, expected: Point) {
        let frame = RoundedFrame(frame: Self.sheetFrame, cornerRadius: 26)

        #expect(frame.clamped(point) == expected)
    }

    @Test("a drag past a rounded corner is kept inside the corner's arc")
    func clampedToArc() {
        let frame = RoundedFrame(frame: Fixtures.rect(0, 0, 101, 101), cornerRadius: 20)

        let clamped = frame.clamped(Point(x: 500, y: 500))

        // Limited to (100, 100) first, then moved toward the arc's centre,
        // (81, 81), to one point inside the arc, on the diagonal.
        let offset = 19 / 2.0.squareRoot()
        #expect(abs(clamped.x - (81 + offset)) < 1e-9)
        #expect(abs(clamped.y - (81 + offset)) < 1e-9)
        #expect(frame.contains(clamped))
    }

    @Test("a frame's corners are rounded to at most half its shorter side")
    func radiusCut() {
        let frame = RoundedFrame(frame: Fixtures.rect(0, 0, 40, 10), cornerRadius: 26)

        #expect(frame.contains(Point(x: 5, y: 5)))
        #expect(!frame.contains(Point(x: 0.5, y: 0.5)))
        #expect(frame.contains(Point(x: 20, y: 0)))
    }

    @Test("a frame with square corners keeps a point on its edge")
    func squareCorners() {
        let frame = RoundedFrame(frame: Fixtures.rect(10, 10, 100, 100), cornerRadius: 0)

        #expect(frame.clamped(Point(x: 0, y: 500)) == Point(x: 10, y: 109))
        #expect(frame.contains(Point(x: 10, y: 10)))
        #expect(!frame.contains(Point(x: 110, y: 50)))
    }
}
