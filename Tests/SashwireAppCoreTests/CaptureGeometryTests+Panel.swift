import SashwireAppCore
import SashwireCore
import Testing

// A panel or sheet shown with the window: the crop covers both, on the
// window's display.
extension CaptureGeometryTests {
    @Suite("Capture geometry: panels")
    struct Panel {
        private static let pane = PixelSize(width: 800, height: 460)

        // A TextEdit window on the main display, and its Open panel, which
        // reaches below it.
        private static let window = Fixtures.rect(100, 100, 880, 448)
        private static let openPanel = Fixtures.rect(300, 150, 586, 488)

        @Test("a panel widens the crop to cover the window and the panel")
        func panelWidensCrop() throws {
            let config = try #require(
                CaptureGeometry.configuration(
                    window: Self.window, displays: [Fixtures.main], pane: Self.pane,
                    including: [Self.openPanel]))

            // (100, 100) to (980, 638): the window's left and top, the
            // window's right and the panel's bottom.
            let union = Fixtures.rect(100, 100, 880, 538)
            let expected = CaptureGeometry.configuration(
                window: union, displays: [Fixtures.main], pane: Self.pane)
            #expect(config.sourceRect == union)
            #expect(config == expected)
        }

        @Test("the crop covers every sheet hanging from the window")
        func coversEverySheet() throws {
            let sheet = Fixtures.rect(190, 128, 700, 500)
            let alert = Fixtures.rect(60, 150, 420, 560)

            let config = try #require(
                CaptureGeometry.configuration(
                    window: Self.window, displays: [Fixtures.main], pane: Self.pane,
                    including: [alert, sheet]))

            // (60, 100) to (980, 710): the alert's left and bottom, the
            // window's top and right.
            #expect(config.sourceRect == Fixtures.rect(60, 100, 920, 610))
        }

        // The union is mostly on the right display, the window on the main
        // one: the window decides, and the crop stops at its display's edge.
        @Test("the widened crop stays on the window's display, cut at its edge")
        func cropStaysOnWindowDisplay() throws {
            let window = Fixtures.rect(1000, 100, 400, 300)
            let panel = Fixtures.rect(1300, 150, 586, 488)

            let config = try #require(
                CaptureGeometry.configuration(
                    window: window, displays: [Fixtures.main, Fixtures.right], pane: Self.pane,
                    including: [panel]))

            #expect(config.displayID == Fixtures.main.id)
            #expect(config.sourceRect == Fixtures.rect(1000, 100, 440, 538))
        }

        @Test(
            "a panel whose frame isn't finite or has no area leaves the crop to the window",
            arguments: [
                Fixtures.rect(.nan, 150, 586, 488), Fixtures.rect(300, 150, .infinity, 488),
                Fixtures.rect(300, 150, 0, 488),
            ]
        )
        func unusablePanelIgnored(panel: Rect) {
            let windowOnly = CaptureGeometry.configuration(
                window: Self.window, displays: [Fixtures.main], pane: Self.pane)

            let config = CaptureGeometry.configuration(
                window: Self.window, displays: [Fixtures.main], pane: Self.pane, including: [panel])

            #expect(windowOnly != nil)
            #expect(config == windowOnly)
        }
    }
}
