import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

// CAS-110 review 2, Important 2: a drag or release the CLI marks past the
// picture's edge, clamped to it, maps onto whatever lies at the edge. The
// injector lets nothing take such a point: a drag is kept on its press's
// part or dropped, a release left unmoved.
extension InputInjectorTests.Menus {
    // A menu lying wholly over the document, against its right edge: the
    // document alone fills the picture.
    static let innerMenu = Fixtures.rect(700, 300, 280, 200)

    // Review 2, H3: past the context menu's right edge, the picture's.
    @Test("a drag and a release past a menu at the picture's edge pick none of its items")
    func pastMenuEdge() async throws {
        let press = Self.spot(500, 300)
        let edge = Self.spot(1150, 600)
        let rig = try Self.rig(
            showing: [Self.contextMenu], match: nil,
            windows: [Self.menuWindow(Self.contextMenu), Self.documentWindow])

        _ = await rig.injector.inject(Fixtures.mouse(.down, .right, at: press.pixel))
        let drag = await rig.injector.inject(
            Fixtures.mouse(.drag, .right, at: edge.pixel, isPastEdge: true))
        let up = await rig.injector.inject(
            Fixtures.mouse(.up, .right, at: edge.pixel, isPastEdge: true))

        #expect([drag, up] == [.dropped(.nothingToPost), .posted])
        #expect(
            rig.poster.posted.last
                == Fixtures.postedMouse(.up, .right, at: press.point, clickCount: 1))
    }

    // Selecting text past the picture's bottom edge, below the document:
    // the drags go on, kept on it, asking nothing where they map.
    @Test("a drag past the picture's edge is kept on its press's part, and released there")
    func selectionPastEdge() async throws {
        let edge = Self.spot(300, 760)
        let kept = Point(x: 300, y: 547)
        let rig = try Self.rig(
            showing: [Self.whereMenu], match: nil, windows: [Self.documentWindow])

        _ = await rig.injector.inject(Fixtures.mouse(.down, .left, at: Self.spot(300, 300).pixel))
        let drag = await rig.injector.inject(
            Fixtures.mouse(.drag, .left, at: edge.pixel, isPastEdge: true))
        let up = await rig.injector.inject(
            Fixtures.mouse(.up, .left, at: edge.pixel, isPastEdge: true))

        #expect([drag, up] == [.posted, .posted])
        #expect(rig.focus.windowReadCount == 3)
        #expect(
            rig.poster.posted.suffix(2) == [
                Fixtures.postedMouse(.drag, .left, at: kept, clickCount: 1),
                Fixtures.postedMouse(.up, .left, at: kept, clickCount: 1),
            ])
    }

    // The release maps onto the document, its press's part, where the
    // menu lies over it: posted there, it would pick the item.
    @Test("a release past the edge where a menu lies over the window goes up at its press")
    func pastEdgeOverMenu() async throws {
        let press = Self.spot(600, 250)
        let edge = Self.spot(980, 400)
        let rig = try Self.rig(
            showing: [], match: nil,
            windows: [Self.menuWindow(Self.innerMenu), Self.documentWindow])

        _ = await rig.injector.inject(Fixtures.mouse(.down, .right, at: press.pixel))
        _ = await rig.injector.inject(Fixtures.mouse(.drag, .right, at: Self.spot(900, 400).pixel))
        _ = await rig.injector.inject(
            Fixtures.mouse(.drag, .right, at: edge.pixel, isPastEdge: true))
        let up = await rig.injector.inject(
            Fixtures.mouse(.up, .right, at: edge.pixel, isPastEdge: true))

        #expect(up == .posted)
        #expect(
            rig.poster.posted.last
                == Fixtures.postedMouse(.up, .right, at: press.point, clickCount: 1))
    }
}
