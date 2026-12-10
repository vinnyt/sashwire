import SashwireCore
import Testing

@testable import SashwireAppCore

// While the picture shows the shared window's Open or Save panel centred
// over a dimmed backdrop, only the panel's place in the picture maps to
// the screen: to the panel's real position. The backdrop maps nowhere.
@Suite("Share geometry: panel picture")
struct ShareGeometryPanelPictureTests {
    typealias Fixtures = AppCoreFixtures

    // The panel at (300, 150), 400 × 300 points on the Retina main
    // display, captured at 800 × 600 and drawn at (480, 148) on a
    // 1760 × 896 canvas: the document's size.
    static let panelConfig = config(
        output: PixelSize(width: 800, height: 600),
        picture: PanelPicture(canvas: PixelSize(width: 1760, height: 896), left: 480, top: 148))
    static let geometry = ShareGeometry(display: Fixtures.main.frame, config: panelConfig)

    @Test(
        "a pixel in the panel maps to its point on the screen, at the display's scale",
        arguments: [
            (Point(x: 580, y: 198), Point(x: 350, y: 175)),
            (Point(x: 480, y: 148), Point(x: 300, y: 150)),
            (Point(x: 1279, y: 747), Point(x: 699.5, y: 449.5)),
        ])
    func panelPixelMaps(pixel: Point, expected: Point) {
        #expect(Self.geometry.screenPoint(pixel, clamp: .inside) == expected)
    }

    @Test(
        "a pixel on the dimmed backdrop maps to no point",
        arguments: [
            Point(x: 479, y: 198), Point(x: 1280, y: 198), Point(x: 580, y: 147),
            Point(x: 580, y: 748), Point(x: 10, y: 10), Point(x: 1700, y: 850),
        ])
    func backdropMapsNowhere(pixel: Point) {
        #expect(Self.geometry.screenPoint(pixel, clamp: .inside) == nil)
    }

    @Test(
        "a drag or release off the panel is kept at the panel's edge",
        arguments: [
            (Point(x: 10, y: 198), Point(x: 300, y: 175)),
            (Point(x: 5000, y: 5000), Point(x: 699.5, y: 449.5)),
        ])
    func clampsToPanel(pixel: Point, expected: Point) {
        #expect(Self.geometry.screenPoint(pixel, clamp: .toEdge) == expected)
    }

    @Test("the picture shows the panel, the canvas's size until a frame is sent")
    func canvasIsFrameSize() {
        #expect(Self.geometry.content == .panel)
        #expect(Self.geometry.frameSize == PixelSize(width: 1760, height: 896))
    }

    @Test("a frame of another size scales the panel's place with it")
    func otherFrameSizeScales() {
        var geometry = Self.geometry
        geometry.noteFrame(width: 880, height: 448)

        #expect(geometry.screenPoint(Point(x: 290, y: 99), clamp: .inside) == Point(x: 350, y: 175))
    }

    @Test("a picture fitted to a smaller pane maps through the panel scaled with it")
    func fittedPicture() {
        let fitted = Self.config(
            output: PixelSize(width: 400, height: 300),
            picture: PanelPicture(canvas: PixelSize(width: 880, height: 448), left: 240, top: 74))
        let geometry = ShareGeometry(display: Fixtures.main.frame, config: fitted)

        let point = geometry.screenPoint(Point(x: 340, y: 124), clamp: .inside)

        #expect(point == Point(x: 400, y: 200))
    }

    @Test("when the panel closes, the window maps as before")
    func windowAgain() {
        var geometry = Self.geometry
        geometry.reconfigure(Fixtures.inputConfig)

        #expect(geometry.content == .window)
        #expect(geometry.frameSize == Fixtures.inputConfig.outputSize)
    }

    // The panel captured into frames of `output`, drawn as `picture`.
    static func config(output: PixelSize, picture: PanelPicture) -> CaptureConfig {
        CaptureConfig(
            displayID: 1, sourceRect: Fixtures.rect(300, 150, 400, 300), outputSize: output,
            filter: .app(excluding: [42]), panel: picture)
    }
}
