import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

// Input while the picture shows the shared window's Open or Save panel
// centred over a dimmed backdrop: a click or scroll on the panel goes to
// the panel's real position; one on the backdrop is dropped before any
// focus check, so nothing on the Mac moves; keys go to the panel.
extension InputInjectorTests {
    @Suite("Input injector: Open and Save panels", .timeLimit(.minutes(1)))
    struct OpenPanel {
        // The panel at (300, 150), 400 × 300 points on the Retina main
        // display, drawn at (480, 148) on a 1760 × 896 canvas.
        static let panelFrame = Fixtures.rect(300, 150, 400, 300)
        static let openMatch = PanelMatch(kind: .panel, frames: [panelFrame])
        static let config = CaptureConfig(
            displayID: 1, sourceRect: panelFrame, outputSize: PixelSize(width: 800, height: 600),
            filter: .app(excluding: [42]),
            panel: PanelPicture(canvas: PixelSize(width: 1760, height: 896), left: 480, top: 148))

        // A pixel on the panel, and its point on the screen.
        static let onPanel = (pixel: Point(x: 580, y: 198), point: Point(x: 350, y: 175))

        // A pixel on the backdrop, over the document's top left corner.
        static let onBackdrop = Point(x: 100, y: 100)

        @Test("a click on the panel is posted at the panel's point on the screen")
        func clickOnPanelPosted() async {
            let rig = Self.rig(focus: FakeFocus(states: [.focused], match: Self.openMatch))

            let result = await rig.injector.inject(
                Fixtures.mouse(.down, .left, at: Self.onPanel.pixel))

            #expect(result == .posted)
            #expect(
                rig.poster.posted == [
                    Fixtures.postedMove(to: Self.onPanel.point),
                    Fixtures.postedMouse(.down, .left, at: Self.onPanel.point, clickCount: 1),
                ])
        }

        @Test(
            "a click or scroll on the dimmed backdrop is dropped before any focus check",
            arguments: [
                Fixtures.mouse(.down, .left, at: onBackdrop),
                Fixtures.mouse(.scroll, .noButton, at: onBackdrop, scrollY: 3),
            ])
        func backdropDropped(event: InputEvent) async {
            let rig = Self.rig(focus: FakeFocus(states: [.panelBehind], match: Self.openMatch))

            let result = await rig.injector.inject(event)

            #expect(result == .dropped(.outsideWindow))
            #expect(rig.focus.calls.isEmpty)
            #expect(rig.poster.posted.isEmpty)
        }

        // The tracker still shows the panel for up to a second.
        @Test("a click where the panel was, once it closed, is dropped")
        func closedPanelDropped() async {
            let rig = Self.rig(focus: FakeFocus(states: [.focused], match: nil))

            let result = await rig.injector.inject(
                Fixtures.mouse(.down, .left, at: Self.onPanel.pixel))

            #expect(result == .dropped(.outsideWindow))
            #expect(rig.poster.posted.isEmpty)
        }

        @Test("a key goes to the panel")
        func keyPosted() async {
            let rig = Self.rig(focus: FakeFocus(states: [.focused], match: Self.openMatch))

            let result = await rig.injector.inject(Fixtures.keyDown(0, "a"))

            #expect(result == .posted)
            #expect(rig.poster.posted == [Fixtures.postedKey(.down, 0, "a")])
        }

        @Test("a click on a panel behind another app makes the app frontmost, not the window")
        func panelBehindActivates() async {
            let rig = Self.rig(
                focus: FakeFocus(states: [.panelBehind, .focused], match: Self.openMatch))

            let result = await rig.injector.inject(
                Fixtures.mouse(.down, .left, at: Self.onPanel.pixel))

            #expect(result == .posted)
            #expect(rig.focus.calls == [.state, .activate, .state])
        }

        // An injector mapping into the panel picture, whose focus checks
        // answer with `focus`.
        static func rig(focus: FakeFocus) -> InjectorRig {
            InjectorRig(
                focus: focus, geometry: ShareGeometry(display: Fixtures.main.frame, config: config))
        }
    }
}
