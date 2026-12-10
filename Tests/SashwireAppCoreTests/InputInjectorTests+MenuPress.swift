import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

// CAS-110 review 3, Important 1: on a Mac, a press on an item of an open
// menu (opened by a click, so it stays open), dragged off it and released
// outside, picks nothing: the menu closes, or stays open. A release whose
// point can't be trusted would go up at the press, on that item, so it
// goes up where no menu lies instead.
extension InputInjectorTests.Menus {
    // In `gapRig`, the first point tried beside the context menu, nearest
    // the press at (1050, 600), that lies on the document: outside the
    // menu's top-left corner.
    static let besideMenu = Point(x: 509, y: 309)

    @Test("a press on a menu's item, dragged where nothing may take it, is released under no menu")
    func menuPressReleasedOff() async throws {
        let gap = Self.spot(1200, 350)
        let rig = try Self.gapRig()

        _ = await rig.injector.inject(
            Fixtures.mouse(.down, .left, at: Self.spot(1050, 600).pixel))
        let drag = await rig.injector.inject(Fixtures.mouse(.drag, .left, at: gap.pixel))
        let up = await rig.injector.inject(Fixtures.mouse(.up, .left, at: gap.pixel))

        #expect([drag, up] == [.dropped(.nothingToPost), .posted])
        #expect(
            rig.poster.posted.last
                == Fixtures.postedMouse(.up, .left, at: Self.besideMenu, clickCount: 1))
    }

    // Past the submenu's right edge, the picture's.
    @Test("a press on a menu's item released past the picture's edge goes up under no menu")
    func menuPressReleasedPastEdge() async throws {
        let rig = try Self.gapRig()

        _ = await rig.injector.inject(
            Fixtures.mouse(.down, .left, at: Self.spot(1050, 600).pixel))
        let up = await rig.injector.inject(
            Fixtures.mouse(.up, .left, at: Self.spot(1300, 600).pixel, isPastEdge: true))

        #expect(up == .posted)
        #expect(
            rig.poster.posted.last
                == Fixtures.postedMouse(.up, .left, at: Self.besideMenu, clickCount: 1))
    }

    @Test(
        "a press on a menu's item released by the injector goes up under no menu",
        arguments: [ReleaseCall.stop, .releaseHeld])
    func menuPressForcedRelease(call: ReleaseCall) async throws {
        let rig = try Self.gapRig()

        _ = await rig.injector.inject(
            Fixtures.mouse(.down, .left, at: Self.spot(1050, 600).pixel))
        _ = await rig.injector.inject(
            Fixtures.mouse(.drag, .left, at: Self.spot(1200, 350).pixel))
        await call.make(rig.injector)

        #expect(
            rig.poster.posted.last
                == Fixtures.postedMouse(.up, .left, at: Self.besideMenu, clickCount: 1))
    }

    // None of the points tried lies on the shared window: the first on
    // none of the app's menus is taken, where the up still goes to the app
    // that took the down.
    @Test("with no window of the app beside a pressed menu, its release goes up beside it")
    func menuPressNothingBeside() async throws {
        let rig = try Self.rig(
            showing: [Self.contextMenu], match: nil, windows: [Self.menuWindow(Self.contextMenu)])

        _ = await rig.injector.inject(
            Fixtures.mouse(.down, .left, at: Self.spot(1050, 600).pixel))
        await rig.injector.releaseHeld()

        #expect(
            rig.poster.posted.last
                == Fixtures.postedMouse(.up, .left, at: Point(x: 1151, y: 600), clickCount: 1))
    }

    // A known limit: with the app's menus at every point tried, the
    // release goes up where the pointer last went, on the pressed item.
    @Test("with menus all around a pressed menu, its release goes up where the pointer went")
    func menuPressSurrounded() async throws {
        let around = ScreenWindow(
            windowID: 52, frame: Fixtures.main.frame, ownerPID: 100, layer: 101)
        let press = Self.spot(1050, 600)
        let rig = try Self.rig(
            showing: [Self.contextMenu], match: nil,
            windows: [Self.menuWindow(Self.contextMenu), around])

        _ = await rig.injector.inject(Fixtures.mouse(.down, .left, at: press.pixel))
        await rig.injector.releaseHeld()

        #expect(
            rig.poster.posted.last
                == Fixtures.postedMouse(.up, .left, at: press.point, clickCount: 1))
    }

    // Pressed on the menu, released on the item: it runs, as on a Mac.
    @Test("a press on a menu's item released on it goes up there")
    func menuPressReleasedOn() async throws {
        let item = Self.spot(1050, 600)
        let rig = try Self.gapRig()

        _ = await rig.injector.inject(Fixtures.mouse(.down, .left, at: item.pixel))
        _ = await rig.injector.inject(Fixtures.mouse(.up, .left, at: item.pixel))

        #expect(
            rig.poster.posted.last
                == Fixtures.postedMouse(.up, .left, at: item.point, clickCount: 1))
    }

    // CAS-110 final review, item 1: another document of the app beside the
    // menu is passed over for the shared window, which an up can't act on.
    @Test("a pressed menu's release goes up on the shared window before another of the app's")
    func menuPressPrefersShared() async throws {
        let other = ScreenWindow(
            windowID: 43, frame: Fixtures.rect(1150, 100, 290, 800), ownerPID: 100, layer: 0)
        let rig = try Self.rig(
            showing: [Self.contextMenu], match: nil,
            windows: [Self.menuWindow(Self.contextMenu), other, Self.documentWindow])

        _ = await rig.injector.inject(
            Fixtures.mouse(.down, .left, at: Self.spot(1050, 600).pixel))
        await rig.injector.releaseHeld()

        #expect(
            rig.poster.posted.last
                == Fixtures.postedMouse(.up, .left, at: Self.besideMenu, clickCount: 1))
    }

    // CAS-110 final review, item 2: the submenu closed and the picture
    // shrank while the item was held, so where the release maps can't be
    // trusted; a drag dropped since changes nothing.
    @Test(
        "a pressed menu's release after the mapping changed goes up beside the menu",
        arguments: [true, false])
    func menuPressAfterRemap(isPastEdge: Bool) async throws {
        let rig = try Self.gapRig()
        let shrunk = try #require(
            CaptureGeometry.configuration(
                window: Fixtures.document, displays: [Fixtures.main], pane: Self.pane,
                including: [Self.contextMenu]))
        let gap = Point(x: 2050, y: 50)

        _ = await rig.injector.inject(
            Fixtures.mouse(.down, .left, at: Self.spot(1050, 600).pixel))
        await rig.injector.noteFrame(
            width: shrunk.outputSize.width, height: shrunk.outputSize.height, config: shrunk)
        var drag: InjectionResult?
        if !isPastEdge {
            drag = await rig.injector.inject(Fixtures.mouse(.drag, .left, at: gap))
        }
        let edge = Point(x: Double(shrunk.outputSize.width - 1), y: 600)
        _ = await rig.injector.inject(
            Fixtures.mouse(.up, .left, at: isPastEdge ? edge : gap, isPastEdge: isPastEdge))

        #expect(drag == (isPastEdge ? nil : .dropped(.nothingToPost)))
        #expect(
            rig.poster.posted.last
                == Fixtures.postedMouse(.up, .left, at: Self.besideMenu, clickCount: 1))
    }
}
