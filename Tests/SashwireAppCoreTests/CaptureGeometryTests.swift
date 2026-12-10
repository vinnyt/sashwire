import SashwireAppCore
import SashwireCore
import Testing

@Suite("Capture geometry")
struct CaptureGeometryTests {
    typealias Fixtures = AppCoreFixtures

    private static let pane = PixelSize(width: 800, height: 460)

    @Test("the frame budget leaves room for the frame header and every dirty rect")
    func pixelBudget() {
        #expect(CaptureGeometry.maxPixelBytes == 67_092_453)
    }

    // MARK: - Configuration

    @Test("a window on a display left of the main one is cropped in that display's points")
    func configurationOnLeftDisplay() {
        let config = CaptureGeometry.configuration(
            window: Fixtures.rect(-1000, 0, 800, 600),
            displays: [Fixtures.main, Fixtures.left],
            pane: Self.pane
        )

        let expected = CaptureConfig(
            displayID: 2,
            sourceRect: Fixtures.rect(920, 180, 800, 600),
            outputSize: PixelSize(width: 613, height: 460)
        )
        #expect(config == expected)
    }

    @Test("a window across two displays is captured on the one showing more of it")
    func straddlingPicksLargerOverlap() {
        let config = CaptureGeometry.configuration(
            window: Fixtures.rect(1200, 0, 800, 600),
            displays: [Fixtures.main, Fixtures.right],
            pane: Self.pane
        )

        let expected = CaptureConfig(
            displayID: 2,
            sourceRect: Fixtures.rect(0, 0, 560, 600),
            outputSize: PixelSize(width: 429, height: 460)
        )
        #expect(config == expected)
    }

    @Test("an equal overlap goes to the display listed first")
    func tieGoesToFirstDisplay() {
        let config = CaptureGeometry.configuration(
            window: Fixtures.rect(1240, 0, 400, 300),
            displays: [Fixtures.main, Fixtures.right],
            pane: Self.pane
        )

        #expect(config?.displayID == 1)
    }

    @Test("the display's scale turns the cropped points into source pixels")
    func scaleApplied() {
        let config = CaptureGeometry.configuration(
            window: Fixtures.w42.frame,
            displays: [Fixtures.main],
            pane: PixelSize(width: 2000, height: 2000)
        )

        let expected = CaptureConfig(
            displayID: 1,
            sourceRect: Fixtures.rect(100, 100, 1340, 800),
            outputSize: PixelSize(width: 2000, height: 1194)
        )
        #expect(config == expected)
    }

    @Test("a window on no display can't be captured")
    func offAllDisplays() {
        let config = CaptureGeometry.configuration(
            window: Fixtures.rect(5000, 5000, 800, 600),
            displays: [Fixtures.main, Fixtures.right],
            pane: Self.pane
        )

        #expect(config == nil)
    }

    @Test("an empty pane can't be filled")
    func emptyPane() {
        let config = CaptureGeometry.configuration(
            window: Fixtures.w42.frame,
            displays: [Fixtures.main],
            pane: PixelSize(width: 0, height: 460)
        )

        #expect(config == nil)
    }

    @Test(
        "a window whose frame isn't finite or has no area can't be captured",
        arguments: [
            Fixtures.rect(.nan, 0, 800, 600),
            Fixtures.rect(0, .infinity, 800, 600),
            Fixtures.rect(0, 0, .infinity, 600),
            Fixtures.rect(0, 0, 800, .nan),
            Fixtures.rect(0, 0, 0, 600),
        ]
    )
    func unusableWindow(window: Rect) {
        let config = CaptureGeometry.configuration(
            window: window, displays: [Fixtures.main], pane: Self.pane)

        #expect(config == nil)
    }

    @Test(
        "a display whose scale isn't a usable number can't capture", arguments: [.nan, -1, 1e300])
    func unusableScale(scale: Double) {
        let display = DisplayInfo(id: 1, frame: Fixtures.rect(0, 0, 1440, 900), scale: scale)

        let config = CaptureGeometry.configuration(
            window: Fixtures.w42.frame, displays: [display], pane: Self.pane)

        #expect(config == nil)
    }

    @Test(
        "a display whose frame or scale isn't usable is skipped",
        arguments: [
            DisplayInfo(id: 9, frame: Fixtures.rect(.nan, 0, 1920, 1080), scale: 2),
            DisplayInfo(id: 9, frame: Fixtures.rect(0, .nan, 1920, 1080), scale: 2),
            DisplayInfo(id: 9, frame: Fixtures.rect(0, 0, .infinity, 1080), scale: 2),
            DisplayInfo(id: 9, frame: Fixtures.rect(0, 0, 1920, .infinity), scale: 2),
            DisplayInfo(id: 9, frame: Fixtures.rect(0, 0, 1920, 1080), scale: .nan),
            DisplayInfo(id: 9, frame: Fixtures.rect(0, 0, 1920, 1080), scale: .infinity),
            DisplayInfo(id: 9, frame: Fixtures.rect(0, 0, 1920, 1080), scale: 0),
            DisplayInfo(id: 9, frame: Fixtures.rect(0, 0, 1920, 1080), scale: -2),
        ]
    )
    func unusableDisplaySkipped(display: DisplayInfo) {
        let expected = CaptureGeometry.configuration(
            window: Fixtures.w42.frame, displays: [Fixtures.main], pane: Self.pane)

        let config = CaptureGeometry.configuration(
            window: Fixtures.w42.frame, displays: [display, Fixtures.main], pane: Self.pane)

        #expect(expected != nil)
        #expect(config == expected)
    }

    // MARK: - Output size

    @Test(
        "the output fits the pane and 8192 × 8192 keeping the aspect ratio, never upscaled",
        arguments: [
            (PixelSize(width: 2880, height: 1800), PixelSize(width: 800, height: 460), 736, 460),
            (PixelSize(width: 1000, height: 500), PixelSize(width: 2000, height: 2000), 1000, 500),
            (
                PixelSize(width: 10000, height: 100), PixelSize(width: 20000, height: 20000),
                8192, 81
            ),
        ]
    )
    func outputSize(source: PixelSize, pane: PixelSize, width: Int, height: Int) {
        let size = CaptureGeometry.outputSize(sourcePixels: source, fitting: pane)

        #expect(size == PixelSize(width: width, height: height))
    }

    @Test("an output too large for one frame message is scaled down until it fits")
    func frameBudgetCapsSize() {
        let size = CaptureGeometry.outputSize(
            sourcePixels: PixelSize(width: 6016, height: 3384),
            fitting: PixelSize(width: 20000, height: 20000)
        )

        #expect(size == PixelSize(width: 5452, height: 3067))
    }

    @Test("a very thin source keeps at least one pixel on its short side")
    func thinSourceKeepsOnePixel() {
        let size = CaptureGeometry.outputSize(
            sourcePixels: PixelSize(width: 20000, height: 1),
            fitting: PixelSize(width: 8192, height: 8192)
        )

        #expect(size == PixelSize(width: 8192, height: 1))
    }

    @Test(
        "sources and panes without pixels, or too large to measure, give no size",
        arguments: [
            (PixelSize(width: 0, height: 0), PixelSize(width: 800, height: 460)),
            (PixelSize(width: 800, height: 600), PixelSize(width: 800, height: -1)),
            (PixelSize(width: Int.max, height: 600), PixelSize(width: 800, height: 460)),
            (PixelSize(width: 800, height: 600), PixelSize(width: 800, height: Int.max)),
        ]
    )
    func noOutputSize(source: PixelSize, pane: PixelSize) {
        #expect(CaptureGeometry.outputSize(sourcePixels: source, fitting: pane) == nil)
    }

    // MARK: - Dirty rects

    @Test("dirty rects are rounded outward to whole pixels")
    func dirtyRectsRounded() {
        let rects = CaptureGeometry.dirtyRects(
            [Fixtures.rect(10.4, 20.6, 100.2, 50)], frameWidth: 200, frameHeight: 100)

        #expect(rects == [PixelRect(x: 10, y: 20, width: 101, height: 51)])
    }

    @Test("dirty rects are clamped to the frame")
    func dirtyRectsClamped() {
        let rects = CaptureGeometry.dirtyRects(
            [Fixtures.rect(-10.5, -3, 50, 20), Fixtures.rect(190, 90, 50, 50)],
            frameWidth: 200, frameHeight: 100)

        let expected = [
            PixelRect(x: 0, y: 0, width: 40, height: 17),
            PixelRect(x: 190, y: 90, width: 10, height: 10),
        ]
        #expect(rects == expected)
    }

    @Test(
        "dirty rects that cover no pixel of the frame are dropped",
        arguments: [
            Fixtures.rect(5, 5, 0, 10),
            Fixtures.rect(5, 5, 10, 0),
            Fixtures.rect(50, 50, -10, 10),
            Fixtures.rect(300, 0, 10, 10),
            Fixtures.rect(0, -50, 10, 20),
        ]
    )
    func emptyDirtyRectsDropped(rect: Rect) {
        #expect(CaptureGeometry.dirtyRects([rect], frameWidth: 200, frameHeight: 100).isEmpty)
    }

    @Test(
        "zero or negative dirty rects at fractional positions are dropped, not widened to a pixel",
        arguments: [
            Fixtures.rect(10.2, 5, 0, 10),
            Fixtures.rect(5, 10.2, 10, 0),
            Fixtures.rect(10.7, 5, -0.5, 10),
            Fixtures.rect(5, 10.7, 10, -0.5),
        ]
    )
    func emptyFractionalDirtyRectsDropped(rect: Rect) {
        #expect(CaptureGeometry.dirtyRects([rect], frameWidth: 200, frameHeight: 100).isEmpty)
    }

    @Test(
        "a dirty rect with a NaN, infinite or absurd component makes the whole frame dirty",
        arguments: [Double.nan, .infinity, -.infinity, 1e300], 0..<4
    )
    func unknownDamageIsWholeFrame(value: Double, component: Int) {
        var parts = [10.0, 10, 20, 20]
        parts[component] = value
        let unknown = Fixtures.rect(parts[0], parts[1], parts[2], parts[3])
        let known = Fixtures.rect(1, 1, 5, 5)

        let rects = CaptureGeometry.dirtyRects([known, unknown], frameWidth: 200, frameHeight: 100)

        #expect(rects == [PixelRect(x: 0, y: 0, width: 200, height: 100)])
    }

    @Test("more dirty rects than a frame can carry become the whole frame")
    func tooManyDirtyRects() {
        let many = (0..<1025).map { Fixtures.rect(Double($0 % 200), 0, 1, 1) }

        let rects = CaptureGeometry.dirtyRects(many, frameWidth: 200, frameHeight: 100)

        #expect(rects == [PixelRect(x: 0, y: 0, width: 200, height: 100)])
    }

    @Test("as many dirty rects as a frame can carry are kept")
    func maxDirtyRectsKept() {
        let many = (0..<1024).map { Fixtures.rect(Double($0 % 200), 0, 1, 1) }

        let rects = CaptureGeometry.dirtyRects(many, frameWidth: 200, frameHeight: 100)

        #expect(rects.count == 1024)
    }
}
