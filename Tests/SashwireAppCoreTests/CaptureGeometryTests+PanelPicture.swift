import SashwireCore
import Testing

@testable import SashwireAppCore

// While the shared window's Open or Save panel has the focus, the panel's
// frame is captured and drawn centred on a canvas the window's size, over a
// dimmed backdrop of the window; a panel larger than the window grows the
// canvas to fit it at 1:1. The canvas is fitted to the pane like the
// window, and the panel scaled with it.
@Suite("Capture geometry: panel picture")
struct CaptureGeometryPanelPictureTests {
    typealias Fixtures = AppCoreFixtures

    // A pane larger than any picture here, so nothing is scaled down.
    static let fullPane = PixelSize(width: 4000, height: 4000)

    // The document is 880 × 448 points: 1760 × 896 pixels on the main
    // display, at 2 pixels per point.
    struct Row: Sendable, CustomTestStringConvertible {
        let name: String
        let panel: [Rect]
        let pane: PixelSize
        let crop: Rect
        let output: PixelSize
        let picture: PanelPicture

        var testDescription: String { name }
    }

    static let rows = [
        Row(
            name: "a panel smaller than the window is centred on a canvas the window's size",
            panel: [rect(300, 150, 400, 300)], pane: fullPane, crop: rect(300, 150, 400, 300),
            output: size(800, 600), picture: picture(1760, 896, left: 480, top: 148)),
        Row(
            name: "a panel taller than the window grows the canvas to its height",
            panel: [rect(300, 150, 586, 488)], pane: fullPane, crop: rect(300, 150, 586, 488),
            output: size(1172, 976), picture: picture(1760, 976, left: 294, top: 0)),
        Row(
            name: "a panel larger than the window both ways is the canvas",
            panel: [rect(50, 80, 1000, 600)], pane: fullPane, crop: rect(50, 80, 1000, 600),
            output: size(2000, 1200), picture: picture(2000, 1200, left: 0, top: 0)),
        Row(
            name: "the canvas is fitted to the pane, and the panel scaled with it",
            panel: [rect(300, 150, 400, 300)], pane: size(880, 448),
            crop: rect(300, 150, 400, 300), output: size(400, 300),
            picture: picture(880, 448, left: 240, top: 74)),
        Row(
            name: "a sheet on the panel is captured with it",
            panel: [rect(250, 150, 500, 160), rect(300, 150, 400, 300)], pane: fullPane,
            crop: rect(250, 150, 500, 300), output: size(1000, 600),
            picture: picture(1760, 896, left: 380, top: 148)),
        Row(
            name: "a panel partly off the window's display is cut to it",
            panel: [rect(1300, 150, 400, 300)], pane: fullPane, crop: rect(1300, 150, 140, 300),
            output: size(280, 600), picture: picture(1760, 896, left: 740, top: 148)),
    ]

    @Test("a panel is captured alone and placed on the canvas", arguments: rows)
    func panelPlaced(row: Row) throws {
        let config = try #require(
            CaptureGeometry.panelConfiguration(
                panel: row.panel, over: Fixtures.document, displays: [Fixtures.main],
                pane: row.pane))

        #expect(config.displayID == Fixtures.main.id)
        #expect(config.sourceRect == row.crop)
        #expect(config.outputSize == row.output)
        #expect(config.panel == row.picture)
    }

    @Test(
        "a panel with no usable frame on the window's display gets no configuration",
        arguments: [
            [rect(1500, 100, 400, 300)], [], [rect(300, 150, 0, 300)],
            [rect(.nan, 150, 400, 300)],
        ])
    func unusablePanel(panel: [Rect]) {
        let config = CaptureGeometry.panelConfiguration(
            panel: panel, over: Fixtures.document, displays: [Fixtures.main, Fixtures.right],
            pane: Self.fullPane)

        #expect(config == nil)
    }

    @Test("a window on no display gets no panel configuration")
    func windowOffEveryDisplay() {
        let config = CaptureGeometry.panelConfiguration(
            panel: [Self.rect(300, 150, 400, 300)], over: Self.rect(5000, 5000, 100, 100),
            displays: [Fixtures.main], pane: Self.fullPane)

        #expect(config == nil)
    }

    static func rect(_ x: Double, _ y: Double, _ width: Double, _ height: Double) -> Rect {
        Fixtures.rect(x, y, width, height)
    }

    static func size(_ width: Int, _ height: Int) -> PixelSize {
        PixelSize(width: width, height: height)
    }

    static func picture(_ width: Int, _ height: Int, left: Int, top: Int) -> PanelPicture {
        PanelPicture(canvas: size(width, height), left: left, top: top)
    }
}
