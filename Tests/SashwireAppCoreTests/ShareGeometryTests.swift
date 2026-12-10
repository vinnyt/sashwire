import SashwireCore
import Testing

@testable import SashwireAppCore

// Frame pixels to global points, per axis, from the share's display, its
// capture crop and the size of the last frame sent, kept off the display's
// edges.
@Suite("Share geometry")
struct ShareGeometryTests {
    typealias Fixtures = AppCoreFixtures

    // The whole main display, captured at one pixel per point.
    static let wholeMainConfig = CaptureConfig(
        displayID: 1, sourceRect: Fixtures.rect(0, 0, 1440, 900),
        outputSize: PixelSize(width: 1440, height: 900))
    static let wholeMain = ShareGeometry(display: Fixtures.main.frame, config: wholeMainConfig)

    // The picture shows the app's windows but these: a press on one of
    // them would land where the terminal shows something else.
    @Test("the windows a capture leaves out are followed with each configuration")
    func leftOutFollowed() {
        var geometry = Self.wholeMain
        let leaving = CaptureConfig(
            displayID: 1, sourceRect: Fixtures.rect(0, 0, 1440, 900),
            outputSize: PixelSize(width: 1440, height: 900), filter: .app(excluding: [60, 70]))

        let before = geometry.leftOut
        geometry.reconfigure(leaving)

        #expect(before.isEmpty)
        #expect(geometry.leftOut == [60, 70])
        #expect(ShareGeometry(display: Fixtures.main.frame, config: leaving).leftOut == [60, 70])
    }

    @Test("a frame pixel maps through the capture's crop to a global point")
    func mapsFramePixels() {
        let point = Fixtures.inputGeometry.screenPoint(Fixtures.framePixel, clamp: .inside)

        #expect(point == Fixtures.screenPoint)
    }

    @Test("each axis scales by its own ratio of points to frame pixels")
    func mapsPerAxis() {
        var geometry = Fixtures.inputGeometry
        geometry.noteFrame(width: 800, height: 800)

        let point = geometry.screenPoint(Fixtures.framePixel, clamp: .inside)

        #expect(point == Point(x: -1420, y: 20))
    }

    @Test("a frame of another size rescales the mapping")
    func noteFrameRescales() {
        var geometry = Fixtures.inputGeometry
        geometry.noteFrame(width: 16, height: 8)

        let point = geometry.screenPoint(Point(x: 8, y: 4), clamp: .inside)

        #expect(point == Point(x: -1420, y: 120))
    }

    @Test(
        "a pixel outside the frame, or not finite, maps to nothing unless clamped",
        arguments: [
            Point(x: 1600, y: 0), Point(x: -0.5, y: 0), Point(x: 0, y: 800),
            Point(x: .nan, y: 0), Point(x: .infinity, y: 0),
        ]
    )
    func outsideDropped(pixel: Point) {
        #expect(Fixtures.inputGeometry.screenPoint(pixel, clamp: .inside) == nil)
    }

    @Test("a clamped pixel outside the frame moves to the nearest pixel inside it")
    func clampsToEdge() {
        let point = Fixtures.inputGeometry.screenPoint(Point(x: 2000, y: -5), clamp: .toEdge)

        #expect(point == Point(x: -1020.5, y: -80))
    }

    @Test("a pixel that isn't a number maps to nothing, even clamped")
    func clampedNaNDropped() {
        let point = Fixtures.inputGeometry.screenPoint(Point(x: 0, y: .nan), clamp: .toEdge)

        #expect(point == nil)
    }

    @Test("a new capture configuration resets the frame size to its output size")
    func reconfigureResetsFrame() {
        var geometry = Fixtures.inputGeometry
        geometry.noteFrame(width: 16, height: 8)

        geometry.reconfigure(Fixtures.inputConfig)

        #expect(geometry.frameSize == PixelSize(width: 1600, height: 800))
    }

    @Test("a new capture configuration moves the mapping to its crop")
    func reconfigureMovesCrop() {
        var geometry = Fixtures.inputGeometry
        let config = CaptureConfig(
            displayID: 2, sourceRect: Fixtures.rect(0, 0, 800, 400),
            outputSize: PixelSize(width: 1600, height: 800))

        geometry.reconfigure(config)

        #expect(geometry.sourceRect == config.sourceRect)
        #expect(
            geometry.screenPoint(Fixtures.framePixel, clamp: .inside) == Point(x: -1720, y: -80))
    }

    @Test("a frame with no pixels on a side maps nothing")
    func emptyFrameMapsNothing() {
        var geometry = Fixtures.inputGeometry
        geometry.noteFrame(width: 0, height: 8)

        #expect(geometry.screenPoint(Point(x: 0, y: 0), clamp: .toEdge) == nil)
    }

    @Test("a point that overflows maps to nothing")
    func overflowDropped() {
        let config = CaptureConfig(
            displayID: 2, sourceRect: Fixtures.rect(.greatestFiniteMagnitude, 0, 800, 400),
            outputSize: PixelSize(width: 1600, height: 800))
        let geometry = ShareGeometry(
            display: Fixtures.rect(.greatestFiniteMagnitude, 0, 1920, 1080), config: config)

        #expect(geometry.screenPoint(Fixtures.framePixel, clamp: .inside) == nil)
    }

    // MARK: - Display edges

    // Hot corners, the Dock and the menu bar react at a display's edges,
    // so no posted point is closer than `displayEdgeInset` to them.
    @Test(
        "a point in a display's corner or on its edge is kept 2 points inside it",
        arguments: [
            (Point(x: 0, y: 0), Point(x: 2, y: 2)),
            (Point(x: 1439, y: 0), Point(x: 1438, y: 2)),
            (Point(x: 0, y: 899), Point(x: 2, y: 898)),
            (Point(x: 1439, y: 899), Point(x: 1438, y: 898)),
            (Point(x: 720, y: 0), Point(x: 720, y: 2)),
            (Point(x: 720, y: 899), Point(x: 720, y: 898)),
            (Point(x: 0, y: 450), Point(x: 2, y: 450)),
            (Point(x: 1439, y: 450), Point(x: 1438, y: 450)),
            (Point(x: 1, y: 1.5), Point(x: 2, y: 2)),
        ]
    )
    func displayEdgesInset(pixel: Point, expected: Point) {
        #expect(Self.wholeMain.screenPoint(pixel, clamp: .inside) == expected)
    }

    @Test(
        "a point at least 2 points inside the display is unchanged",
        arguments: [Point(x: 720, y: 450), Point(x: 2, y: 2), Point(x: 1438, y: 898)]
    )
    func interiorUnchanged(pixel: Point) {
        #expect(Self.wholeMain.screenPoint(pixel, clamp: .inside) == pixel)
    }

    @Test("a release dragged off the display is posted 2 points inside its corner")
    func clampedPointInset() {
        let point = Self.wholeMain.screenPoint(Point(x: 5000, y: -5), clamp: .toEdge)

        #expect(point == Point(x: 1438, y: 2))
    }

    @Test("the inset follows a display away from the origin")
    func insetOnOtherDisplay() {
        let config = CaptureConfig(
            displayID: 2, sourceRect: Fixtures.rect(0, 0, 1920, 1080),
            outputSize: PixelSize(width: 1920, height: 1080))
        let geometry = ShareGeometry(display: Fixtures.left.frame, config: config)

        #expect(geometry.screenPoint(Point(x: 0, y: 0), clamp: .inside) == Point(x: -1918, y: -178))
        #expect(
            geometry.screenPoint(Point(x: 1919, y: 1079), clamp: .inside) == Point(x: -2, y: 898))
    }

    @Test("a display whose frame isn't finite maps nothing")
    func nonFiniteDisplayDropped() {
        let geometry = ShareGeometry(
            display: Fixtures.rect(0, 0, .infinity, 900), config: Self.wholeMainConfig)

        #expect(geometry.screenPoint(Point(x: 720, y: 450), clamp: .inside) == nil)
    }
}
