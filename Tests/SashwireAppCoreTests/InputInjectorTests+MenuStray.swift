import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

// A drag or release of a held button whose point can't be trusted: the
// picture grew under it (a menu its press opened), or its decision came
// late, saw its point move, or found nothing that may take it. A release
// then goes up where the pointer last went, as the Mac last saw it, so it
// never picks an item the terminal's pointer wasn't shown over.
extension InputInjectorTests.Menus {
    typealias Fixtures = AppCoreFixtures

    // CAS-110 review 1, Important 1: the document in an 800 × 460 pane,
    // and the context menu a right press near its bottom-right corner
    // opens, reaching past it.
    static let smallPane = PixelSize(width: 800, height: 460)
    static let cornerMenu = Fixtures.rect(900, 450, 250, 300)

    // The press's pixel, near the document's bottom-right corner.
    static let cornerPixel = Point(x: 790, y: 399)

    // A submenu of the context menu, beside it, below its top; the
    // picture still shows a point at 2 pixels.
    static let submenu = Fixtures.rect(1150, 400, 150, 300)

    // The press opens the menu, the picture grows to show it, and the
    // terminal's pointer, unmoved, now lies over one of its items.
    @Test("a release that doesn't move after the picture grows goes up where its press went down")
    func releaseAfterGrowth() async throws {
        let (rig, grown) = try Self.growingRig()
        let press = try Self.point(of: Self.cornerPixel, in: Self.alone())
        let moved = try Self.point(of: Self.cornerPixel, in: grown)

        _ = await rig.injector.inject(Fixtures.mouse(.down, .right, at: Self.cornerPixel))
        await rig.injector.noteFrame(
            width: grown.outputSize.width, height: grown.outputSize.height, config: grown)
        let up = await rig.injector.inject(Fixtures.mouse(.up, .right, at: Self.cornerPixel))

        #expect(RoundedFrame(frame: Self.cornerMenu, cornerRadius: 0).contains(moved))
        #expect(up == .posted)
        #expect(rig.focus.windowReadCount == 1)
        #expect(
            rig.poster.posted == [
                Fixtures.postedMove(to: press),
                Fixtures.postedMouse(.down, .right, at: press, clickCount: 1),
                Fixtures.postedMouse(.up, .right, at: press, clickCount: 1),
            ])
    }

    @Test("a drag after the picture grows maps as it shows now, and so does its release")
    func dragAfterGrowth() async throws {
        let (rig, grown) = try Self.growingRig()
        let item = try Self.point(of: Self.cornerPixel, in: grown)

        _ = await rig.injector.inject(Fixtures.mouse(.down, .right, at: Self.cornerPixel))
        await rig.injector.noteFrame(
            width: grown.outputSize.width, height: grown.outputSize.height, config: grown)
        _ = await rig.injector.inject(Fixtures.mouse(.drag, .right, at: Self.cornerPixel))
        _ = await rig.injector.inject(Fixtures.mouse(.up, .right, at: Self.cornerPixel))

        #expect(
            rig.poster.posted.suffix(2) == [
                Fixtures.postedMouse(.drag, .right, at: item, clickCount: 1),
                Fixtures.postedMouse(.up, .right, at: item, clickCount: 1),
            ])
    }

    // A press there would land on the context menu, not on the document
    // it was pressed on: kept there, the drag would pick a menu item.
    @Test("a drag where nothing may take it, whose kept point a menu covers, is dropped")
    func dragOffUnderMenu() async throws {
        let press = Self.spot(500, 300)
        let gap = Self.spot(1200, 350)
        let rig = try Self.gapRig()

        _ = await rig.injector.inject(Fixtures.mouse(.down, .right, at: press.pixel))
        let drag = await rig.injector.inject(Fixtures.mouse(.drag, .right, at: gap.pixel))
        let up = await rig.injector.inject(Fixtures.mouse(.up, .right, at: gap.pixel))

        #expect([drag, up] == [.dropped(.nothingToPost), .posted])
        #expect(rig.focus.elementReadCount == 1)
        #expect(
            rig.poster.posted.last
                == Fixtures.postedMouse(.up, .right, at: press.point, clickCount: 1))
    }

    // Owner step 9: the drags reached an item, then left the menu where
    // the last of them couldn't follow. Released where the pointer last
    // went, the item would run.
    @Test("a release left unmoved after a drag reached a menu goes up at the press point")
    func releaseOffMenuAfterItem() async throws {
        let press = Self.spot(500, 300)
        let item = Self.spot(1050, 600)
        let gap = Self.spot(1200, 350)
        let rig = try Self.gapRig()

        _ = await rig.injector.inject(Fixtures.mouse(.down, .right, at: press.pixel))
        let onto = await rig.injector.inject(Fixtures.mouse(.drag, .right, at: item.pixel))
        let off = await rig.injector.inject(Fixtures.mouse(.drag, .right, at: gap.pixel))
        let up = await rig.injector.inject(Fixtures.mouse(.up, .right, at: gap.pixel))

        #expect([onto, off, up] == [.posted, .dropped(.nothingToPost), .posted])
        #expect(
            rig.poster.posted.suffix(2) == [
                Fixtures.postedMouse(.drag, .right, at: item.point, clickCount: 1),
                Fixtures.postedMouse(.up, .right, at: press.point, clickCount: 1),
            ])
    }

    // A drag selecting text past the window's edge is kept on it: its
    // release ends the selection where the drag left it.
    @Test("a release left unmoved after a drag kept on the window goes up where it was kept")
    func releaseAfterKeptDrag() async throws {
        let press = Self.spot(500, 300)
        let rig = try Self.gapRig()

        _ = await rig.injector.inject(Fixtures.mouse(.down, .right, at: press.pixel))
        _ = await rig.injector.inject(
            Fixtures.mouse(.drag, .right, at: Self.spot(1050, 600).pixel))
        let kept = await rig.injector.inject(
            Fixtures.mouse(.drag, .right, at: Self.spot(1050, 200).pixel))
        let up = await rig.injector.inject(
            Fixtures.mouse(.up, .right, at: Self.spot(1050, 200).pixel))

        let edge = Point(x: 979, y: 200)
        #expect([kept, up] == [.posted, .posted])
        #expect(
            rig.poster.posted.suffix(2) == [
                Fixtures.postedMouse(.drag, .right, at: edge, clickCount: 1),
                Fixtures.postedMouse(.up, .right, at: edge, clickCount: 1),
            ])
    }

    // Neither may take a press: a release there would drop onto another
    // app, or onto a window the picture doesn't show.
    @Test(
        "a release over another app's or a left-out window goes up where the pointer last went",
        arguments: [
            ScreenWindow(
                windowID: 70, frame: Fixtures.rect(1000, 150, 200, 200), ownerPID: 200,
                layer: 0),
            ScreenWindow(
                windowID: 60, frame: Fixtures.rect(1000, 150, 200, 200), ownerPID: 100,
                layer: 0),
        ])
    func releaseOverOthers(window: ScreenWindow) async throws {
        let press = Self.spot(500, 300)
        let over = Self.spot(1050, 200)
        let config = try #require(
            CaptureGeometry.configuration(
                window: Fixtures.document, displays: [Fixtures.main], pane: Self.pane,
                including: [Self.contextMenu]))
        let rig = InjectorRig(
            focus: FakeFocus(states: [.focused], windows: [window, Self.documentWindow]),
            geometry: ShareGeometry(
                display: Fixtures.main.frame, config: config.filtered(.app(excluding: [60]))))

        _ = await rig.injector.inject(Fixtures.mouse(.down, .right, at: press.pixel))
        let up = await rig.injector.inject(Fixtures.mouse(.up, .right, at: over.pixel))

        #expect(up == .posted)
        #expect(
            rig.poster.posted.last
                == Fixtures.postedMouse(.up, .right, at: press.point, clickCount: 1))
    }

    // Stopping, or a refusal, releases the button while Accessibility is
    // asked about the release's point: that release then posts nothing.
    @Test(
        "a release while a stray release is decided posts exactly one up",
        arguments: [ReleaseCall.stop, .releaseHeld])
    func releasedDuringDecision(call: ReleaseCall) async throws {
        let rig = try Self.gatedRig()
        let press = Self.spot(500, 300)

        _ = await rig.injector.inject(Fixtures.mouse(.down, .right, at: press.pixel))
        async let up = rig.injector.inject(
            Fixtures.mouse(.up, .right, at: Self.spot(1050, 600).pixel))
        await rig.focus.elementGate.waitForArrivals(1)
        await call.make(rig.injector)
        rig.focus.elementGate.release()

        #expect(await up != .posted)
        let release = Fixtures.postedMouse(.up, .right, at: press.point, clickCount: 1)
        #expect(rig.poster.posted.filter { $0 == release }.count == 1)
        #expect(rig.poster.posted.count == 3)
    }

    // The picture changes while the release is decided: its point, mapped
    // now, is no longer the one decided.
    @Test("a release whose mapping moves while it is decided goes up where the pointer last went")
    func mappingMovedMidDecision() async throws {
        let rig = try Self.gatedRig()
        let press = Self.spot(500, 300)
        let alone = try Self.alone(pane: Self.pane)

        _ = await rig.injector.inject(Fixtures.mouse(.down, .right, at: press.pixel))
        async let up = rig.injector.inject(
            Fixtures.mouse(.up, .right, at: Self.spot(1050, 600).pixel))
        await rig.focus.elementGate.waitForArrivals(1)
        await rig.injector.noteFrame(
            width: alone.outputSize.width, height: alone.outputSize.height, config: alone)
        rig.focus.elementGate.release()

        #expect(await up == .posted)
        #expect(
            rig.poster.posted.last
                == Fixtures.postedMouse(.up, .right, at: press.point, clickCount: 1))
    }

    // How a test releases the buttons held.
    enum ReleaseCall: Sendable {
        case stop
        case releaseHeld

        func make(_ injector: InputInjector) async {
            switch self {
            case .stop:
                await injector.stop()
            case .releaseHeld:
                await injector.releaseHeld()
            }
        }
    }

    // An injector showing the document alone in `smallPane`, where the
    // window server finds the document, then the corner menu over it; and
    // the picture grown to show the menu.
    static func growingRig() throws -> (InjectorRig, CaptureConfig) {
        let grown = try #require(
            CaptureGeometry.configuration(
                window: Fixtures.document, displays: [Fixtures.main], pane: smallPane,
                including: [cornerMenu]))
        let rig = InjectorRig(
            focus: FakeFocus(
                states: [.focused], windows: [documentWindow],
                laterWindows: [menuWindow(cornerMenu), documentWindow], element: .menu),
            geometry: ShareGeometry(display: Fixtures.main.frame, config: try alone()))
        return (rig, grown)
    }

    // An injector showing the document, its context menu and a submenu
    // beside it, with a gap above the submenu where nothing may take a
    // press, whose kept point on the document the menu covers.
    static func gapRig() throws -> InjectorRig {
        try rig(
            showing: [contextMenu, submenu], match: nil,
            windows: [
                menuWindow(contextMenu),
                ScreenWindow(windowID: 51, frame: submenu, ownerPID: 100, layer: 101),
                documentWindow,
            ])
    }

    // An injector showing the document and its context menu, whose
    // Accessibility reads wait at a held gate.
    static func gatedRig() throws -> InjectorRig {
        let config = try #require(
            CaptureGeometry.configuration(
                window: Fixtures.document, displays: [Fixtures.main], pane: pane,
                including: [contextMenu]))
        return InjectorRig(
            focus: FakeFocus(
                states: [.focused], windows: [menuWindow(contextMenu), documentWindow],
                element: .menu, elements: .held),
            geometry: ShareGeometry(display: Fixtures.main.frame, config: config))
    }

    // The document captured alone into `pane`.
    static func alone(pane: PixelSize = smallPane) throws -> CaptureConfig {
        try #require(
            CaptureGeometry.configuration(
                window: Fixtures.document, displays: [Fixtures.main], pane: pane))
    }

    // Where `pixel` maps in a picture of `config`, as a drag or release:
    // one past the picture's edge maps to it.
    static func point(of pixel: Point, in config: CaptureConfig) throws -> Point {
        try #require(
            ShareGeometry(display: Fixtures.main.frame, config: config)
                .screenPoint(pixel, clamp: .toEdge))
    }
}
