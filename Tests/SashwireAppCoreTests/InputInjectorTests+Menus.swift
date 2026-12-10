import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

// Drags and releases into a menu its press opened. A pop-up button or a
// right press opens the menu on the press; the item is picked where the
// button is released, often past the part of the window it was pressed
// on. A drag or release off that part is decided as a press there would
// be (the window server's hit, the frame, Accessibility's walk) and goes
// there if a press may land there now. A drag that nothing may take is
// kept on its press's part, if a press there would land on that part;
// otherwise, or when the decision ends past its deadline, it is dropped.
// A release left so goes up where the pointer last went, so a release
// whose press was posted is always posted
// (InputInjectorTests+MenuStray.swift).
extension InputInjectorTests {
    @Suite("Input injector: menus", .timeLimit(.minutes(1)))
    struct Menus {
        // The TextEdit document captured at 2× with whatever it shows: a
        // pixel is (point − (100, 100)) × 2.
        static let pane = PixelSize(width: 2400, height: 2400)

        // The document's Export as PDF sheet, and its Where pop-up's menu,
        // reaching 132 points below the sheet's bottom edge.
        static let sheet = Fixtures.rect(190, 128, 700, 500)
        static let sheetMatch = PanelMatch(kind: .sheet, frames: [sheet], windowIDs: [78])
        static let whereMenu = Fixtures.rect(450, 560, 220, 200)

        // A context menu opened by a right press at (500, 300) in the
        // document, reaching past its bottom-right corner.
        static let contextMenu = Fixtures.rect(510, 310, 640, 440)

        // The windows as the window server's hit test finds them.
        static let documentWindow = ScreenWindow(
            windowID: 42, frame: Fixtures.document, ownerPID: 100, layer: 0)
        static let sheetWindow = ScreenWindow(
            windowID: 78, frame: sheet, ownerPID: 100, layer: 0)

        // A menu window of the app.
        static func menuWindow(_ frame: Rect) -> ScreenWindow {
            ScreenWindow(windowID: 50, frame: frame, ownerPID: 100, layer: 101)
        }

        // A pixel of the picture and the point it maps to.
        static func spot(_ x: Double, _ y: Double) -> (pixel: Point, point: Point) {
            (Point(x: (x - 100) * 2, y: (y - 100) * 2), Point(x: x, y: y))
        }

        // CAS-89 review 3, Minor 1: the release was posted at the sheet's
        // edge, picking another item.
        @Test("a press on the Where pop-up, dragged to its item below the sheet, picks the item")
        func dragOutOfSheetOntoMenu() async throws {
            let press = Self.spot(500, 600)
            let item = Self.spot(560, 700)
            let rig = try Self.rig(
                showing: [Self.sheet, Self.whereMenu], match: Self.sheetMatch,
                windows: [Self.sheetWindow, Self.documentWindow],
                laterWindows: [
                    Self.menuWindow(Self.whereMenu), Self.sheetWindow, Self.documentWindow,
                ])

            _ = await rig.injector.inject(Fixtures.mouse(.down, .left, at: press.pixel))
            let drag = await rig.injector.inject(Fixtures.mouse(.drag, .left, at: item.pixel))
            let release = await rig.injector.inject(Fixtures.mouse(.up, .left, at: item.pixel))

            #expect(drag == .posted)
            #expect(release == .posted)
            #expect(
                rig.poster.posted == [
                    Fixtures.postedMove(to: press.point),
                    Fixtures.postedMouse(.down, .left, at: press.point, clickCount: 1),
                    Fixtures.postedMouse(.drag, .left, at: item.point, clickCount: 1),
                    Fixtures.postedMouse(.up, .left, at: item.point, clickCount: 1),
                ])
        }

        @Test("a right press, dragged onto its context menu past the window, picks the item")
        func rightDragOntoContextMenu() async throws {
            let press = Self.spot(500, 300)
            let item = Self.spot(1050, 600)
            let rig = try Self.rig(
                showing: [Self.contextMenu], match: nil, windows: [Self.documentWindow],
                laterWindows: [Self.menuWindow(Self.contextMenu), Self.documentWindow])

            _ = await rig.injector.inject(Fixtures.mouse(.down, .right, at: press.pixel))
            _ = await rig.injector.inject(Fixtures.mouse(.drag, .right, at: item.pixel))
            _ = await rig.injector.inject(Fixtures.mouse(.up, .right, at: item.pixel))

            #expect(
                rig.poster.posted.suffix(2) == [
                    Fixtures.postedMouse(.drag, .right, at: item.point, clickCount: 1),
                    Fixtures.postedMouse(.up, .right, at: item.point, clickCount: 1),
                ])
        }

        // Released there, a drag-and-drop would drop onto whatever lies
        // under the picture's empty part: another app's window, or the
        // desktop. A press at the kept point would land on the document.
        @Test(
            "a drag past the window where no window may take it is kept on it, and released there")
        func dragOffMenuKept() async throws {
            let press = Self.spot(500, 300)
            let empty = Self.spot(1050, 200)
            let rig = try Self.rig(
                showing: [Self.contextMenu], match: nil,
                windows: [Self.menuWindow(Self.contextMenu), Self.documentWindow])

            _ = await rig.injector.inject(Fixtures.mouse(.down, .right, at: press.pixel))
            let drag = await rig.injector.inject(Fixtures.mouse(.drag, .right, at: empty.pixel))
            let release = await rig.injector.inject(
                Fixtures.mouse(.up, .right, at: empty.pixel))

            let kept = Point(x: 979, y: 200)
            #expect([drag, release] == [.posted, .posted])
            #expect(rig.focus.windowReadCount == 5)
            #expect(
                rig.poster.posted.suffix(2) == [
                    Fixtures.postedMouse(.drag, .right, at: kept, clickCount: 1),
                    Fixtures.postedMouse(.up, .right, at: kept, clickCount: 1),
                ])
        }

        // The hit test waits on the main actor, and the walk on the app.
        // The press went down, so its release must go up: where the
        // pointer last went, not clamped onto the document under the menu
        // (CAS-110 review 1, Important 4: that picked another item).
        @Test("a drag whose decision ends past its deadline is dropped; a release goes up unmoved")
        func lateDecisionKept() async throws {
            let clock = FakeInputClock()
            let press = Self.spot(500, 300)
            let item = Self.spot(1050, 600)
            let rig = try Self.rig(
                showing: [Self.contextMenu], match: nil, windows: [Self.documentWindow],
                laterWindows: [Self.menuWindow(Self.contextMenu), Self.documentWindow],
                clock: clock, hitTime: .milliseconds(200))

            let down = await rig.injector.inject(Fixtures.mouse(.down, .right, at: press.pixel))
            let drag = await rig.injector.inject(Fixtures.mouse(.drag, .right, at: item.pixel))
            let up = await rig.injector.inject(Fixtures.mouse(.up, .right, at: item.pixel))

            #expect([down, drag, up] == [.posted, .dropped(.nothingToPost), .posted])
            #expect(
                rig.poster.posted.suffix(2) == [
                    Fixtures.postedMouse(.down, .right, at: press.point, clickCount: 1),
                    Fixtures.postedMouse(.up, .right, at: press.point, clickCount: 1),
                ])
        }

        @Test("a drag on its press's part asks nothing; one off it is decided as a press")
        func strayDecided() async throws {
            let rig = try Self.rig(
                showing: [Self.contextMenu], match: nil, windows: [Self.documentWindow],
                laterWindows: [Self.menuWindow(Self.contextMenu), Self.documentWindow])

            _ = await rig.injector.inject(
                Fixtures.mouse(.down, .right, at: Self.spot(500, 300).pixel))
            let afterPress = rig.focus.windowReadCount
            _ = await rig.injector.inject(
                Fixtures.mouse(.drag, .right, at: Self.spot(600, 400).pixel))
            let afterInside = rig.focus.windowReadCount
            _ = await rig.injector.inject(
                Fixtures.mouse(.drag, .right, at: Self.spot(1050, 600).pixel))

            #expect(afterPress == 1)
            #expect(afterInside == 1)
            #expect(rig.focus.windowReadCount == 3)
            #expect(rig.focus.elementReadCount == 1)
        }

        // An injector capturing the document with `shown` into `pane`,
        // whose focus check finds `match`, whose hit test finds the first
        // of `windows` holding a point, then of `laterWindows`, if given,
        // from the second read on, each moving `clock` on by `hitTime`,
        // and where Accessibility finds a menu.
        static func rig(
            showing shown: [Rect], match: PanelMatch?, windows: [ScreenWindow],
            laterWindows: [ScreenWindow]? = nil, clock: FakeInputClock = FakeInputClock(),
            hitTime: Duration = .zero
        ) throws -> InjectorRig {
            let config = try #require(
                CaptureGeometry.configuration(
                    window: Fixtures.document, displays: [Fixtures.main], pane: pane,
                    including: shown))
            return InjectorRig(
                focus: FakeFocus(
                    states: [.focused], match: match, windows: windows,
                    laterWindows: laterWindows, element: .menu, clock: clock,
                    hitTime: hitTime),
                clock: clock,
                geometry: ShareGeometry(display: Fixtures.main.frame, config: config))
        }
    }
}
