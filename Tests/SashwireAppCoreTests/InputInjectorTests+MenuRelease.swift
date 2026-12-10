import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

// A release whose own point can't be trusted goes up where the pointer
// last went, unless a menu lies there: the Mac would then pick the item
// under it, though the terminal's pointer has left it. It goes up at its
// press instead, as after a drag onto a menu (CAS-110 review 2).
extension InputInjectorTests.Menus {
    // Review 2, H1a: the drag over the menu lies on the document it was
    // pressed on, so it is posted without a hit test, and the next drag,
    // into the gap beside the submenu, is dropped.
    @Test("a release left unmoved after a drag over a menu inside the window goes up at the press")
    func releaseAfterDragOverMenu() async throws {
        let press = Self.spot(500, 300)
        let overItem = Self.spot(600, 400)
        let gap = Self.spot(1200, 350)
        let rig = try Self.gapRig()

        _ = await rig.injector.inject(Fixtures.mouse(.down, .right, at: press.pixel))
        _ = await rig.injector.inject(Fixtures.mouse(.drag, .right, at: overItem.pixel))
        _ = await rig.injector.inject(Fixtures.mouse(.drag, .right, at: gap.pixel))
        let up = await rig.injector.inject(Fixtures.mouse(.up, .right, at: gap.pixel))

        #expect(up == .posted)
        #expect(rig.focus.elementReadCount == 1)
        #expect(
            rig.poster.posted.suffix(2) == [
                Fixtures.postedMouse(.drag, .right, at: overItem.point, clickCount: 1),
                Fixtures.postedMouse(.up, .right, at: press.point, clickCount: 1),
            ])
    }

    // Review 2, H1b: the drag and release onto the item past the window
    // are decided past their deadline.
    @Test("a release decided late after a drag over a menu inside the window goes up at the press")
    func lateReleaseAfterDragOverMenu() async throws {
        let press = Self.spot(500, 300)
        let item = Self.spot(1050, 600)
        let rig = try Self.rig(
            showing: [Self.contextMenu], match: nil, windows: [Self.documentWindow],
            laterWindows: [Self.menuWindow(Self.contextMenu), Self.documentWindow],
            clock: FakeInputClock(), hitTime: .milliseconds(200))

        _ = await rig.injector.inject(Fixtures.mouse(.down, .right, at: press.pixel))
        _ = await rig.injector.inject(
            Fixtures.mouse(.drag, .right, at: Self.spot(600, 400).pixel))
        let drag = await rig.injector.inject(Fixtures.mouse(.drag, .right, at: item.pixel))
        let up = await rig.injector.inject(Fixtures.mouse(.up, .right, at: item.pixel))

        #expect([drag, up] == [.dropped(.nothingToPost), .posted])
        #expect(
            rig.poster.posted.last
                == Fixtures.postedMouse(.up, .right, at: press.point, clickCount: 1))
    }

    // Review 2, Minor 2: a refusal (remote viewing turned off) or a
    // dropped connection releases the button held on a menu's item.
    @Test(
        "a button released by the injector after a drag onto a menu goes up at its press",
        arguments: [ReleaseCall.stop, .releaseHeld])
    func forcedReleaseAfterItem(call: ReleaseCall) async throws {
        let press = Self.spot(500, 300)
        let rig = try Self.gapRig()

        _ = await rig.injector.inject(Fixtures.mouse(.down, .right, at: press.pixel))
        _ = await rig.injector.inject(
            Fixtures.mouse(.drag, .right, at: Self.spot(1050, 600).pixel))
        await call.make(rig.injector)

        #expect(
            rig.poster.posted.last
                == Fixtures.postedMouse(.up, .right, at: press.point, clickCount: 1))
    }

    @Test(
        "a button released by the injector with a menu where the pointer went goes up at its press",
        arguments: [ReleaseCall.stop, .releaseHeld])
    func forcedReleaseOverMenu(call: ReleaseCall) async throws {
        let press = Self.spot(500, 300)
        let rig = try Self.gapRig()

        _ = await rig.injector.inject(Fixtures.mouse(.down, .right, at: press.pixel))
        _ = await rig.injector.inject(
            Fixtures.mouse(.drag, .right, at: Self.spot(600, 400).pixel))
        await call.make(rig.injector)

        #expect(
            rig.poster.posted.last
                == Fixtures.postedMouse(.up, .right, at: press.point, clickCount: 1))
    }

    // Selecting text: nothing but the document lies where the pointer
    // went, so the button goes up there.
    @Test("a button released by the injector off any menu goes up where the pointer went")
    func forcedReleaseOffMenu() async throws {
        let rig = try Self.gapRig()
        let dragged = Self.spot(300, 450)

        _ = await rig.injector.inject(
            Fixtures.mouse(.down, .left, at: Self.spot(500, 300).pixel))
        _ = await rig.injector.inject(Fixtures.mouse(.drag, .left, at: dragged.pixel))
        await rig.injector.releaseHeld()

        #expect(
            rig.poster.posted.last
                == Fixtures.postedMouse(.up, .left, at: dragged.point, clickCount: 1))
    }

    // Review 3, Minor 1: `stop()` asks the window server before it
    // releases, waiting on the main actor; a release decided meanwhile
    // must not post past it. Pressed on the sheet, the release goes onto
    // the document, asking no app.
    @Test("a release decided while the injector stops is dropped, and stop releases its button")
    func releaseDuringStop() async throws {
        let press = Self.spot(500, 300)
        let config = try #require(
            CaptureGeometry.configuration(
                window: Fixtures.document, displays: [Fixtures.main], pane: Self.pane,
                including: [Self.sheet]))
        let focus = FakeFocus(
            states: [.focused], match: Self.sheetMatch,
            windows: [Self.sheetWindow, Self.documentWindow], hits: .held)
        let rig = InjectorRig(
            focus: focus, geometry: ShareGeometry(display: Fixtures.main.frame, config: config))
        focus.windowGate.releaseOne()

        _ = await rig.injector.inject(Fixtures.mouse(.down, .left, at: press.pixel))
        async let up = rig.injector.inject(
            Fixtures.mouse(.up, .left, at: Self.spot(150, 300).pixel))
        await focus.windowGate.waitForArrivals(2)
        async let stopped: Void = rig.injector.stop()
        await focus.windowGate.waitForArrivals(3)
        focus.windowGate.releaseOne()
        let result = await up
        focus.windowGate.release()
        await stopped

        #expect(result == .dropped(.stopped))
        #expect(
            rig.poster.posted.suffix(2) == [
                Fixtures.postedMouse(.down, .left, at: press.point, clickCount: 1),
                Fixtures.postedMouse(.up, .left, at: press.point, clickCount: 1),
            ])
    }
}
