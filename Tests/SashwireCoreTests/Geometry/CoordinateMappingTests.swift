import Testing

@testable import SashwireCore

@Suite("Coordinate mapping: terminal pixels to frame pixels to screen points")
struct CoordinateMappingTests {
    // An 800×600 frame shown at half size, 100 px right of and 40 px below
    // the terminal's top-left.
    private let picture = Rect(
        origin: Point(x: 100, y: 40), size: Size(width: 400, height: 300))
    private let frame = Size(width: 800, height: 600)

    @Test("letterbox fits a wide picture with bars above and below")
    func letterboxWide() {
        let fitted = CoordinateMapping.letterbox(
            Size(width: 200, height: 100),
            in: Rect(origin: Point(x: 0, y: 0), size: Size(width: 100, height: 100)))

        #expect(fitted == Rect(origin: Point(x: 0, y: 25), size: Size(width: 100, height: 50)))
    }

    @Test("letterbox fits a tall picture with bars left and right")
    func letterboxTall() {
        let fitted = CoordinateMapping.letterbox(
            Size(width: 100, height: 200),
            in: Rect(origin: Point(x: 10, y: 20), size: Size(width: 100, height: 100)))

        #expect(fitted == Rect(origin: Point(x: 35, y: 20), size: Size(width: 50, height: 100)))
    }

    @Test("letterbox fills the whole area when the aspect ratios match")
    func letterboxExact() {
        let area = Rect(origin: Point(x: 5, y: 7), size: Size(width: 320, height: 180))

        let fitted = CoordinateMapping.letterbox(Size(width: 160, height: 90), in: area)

        #expect(fitted == area)
    }

    @Test("a point in the picture scales to the frame's pixels")
    func framePixelScales() {
        let pixel = CoordinateMapping.framePixel(
            at: Point(x: 300, y: 190), picture: picture, frameSize: frame)

        #expect(pixel == Point(x: 400, y: 300))
    }

    @Test("points outside the half-open picture rect map to nothing, not to an edge")
    func outsidePictureIsNil() {
        let leftBar = Point(x: 50, y: 190)
        let rightEdge = Point(x: 500, y: 190)  // x == maxX
        let aboveTop = Point(x: 300, y: 39)  // y < minY, e.g. the title row
        let leftEdge = Point(x: 100, y: 190)  // x == minX
        let bottomEdge = Point(x: 300, y: 340)  // y == maxY
        let topEdge = Point(x: 300, y: 40)  // y == minY

        #expect(
            CoordinateMapping.framePixel(at: leftBar, picture: picture, frameSize: frame) == nil)
        #expect(
            CoordinateMapping.framePixel(at: rightEdge, picture: picture, frameSize: frame) == nil)
        #expect(
            CoordinateMapping.framePixel(at: aboveTop, picture: picture, frameSize: frame) == nil)
        #expect(
            CoordinateMapping.framePixel(at: leftEdge, picture: picture, frameSize: frame)
                == Point(x: 0, y: 300))
        #expect(
            CoordinateMapping.framePixel(at: bottomEdge, picture: picture, frameSize: frame) == nil)
        #expect(
            CoordinateMapping.framePixel(at: topEdge, picture: picture, frameSize: frame)
                == Point(x: 400, y: 0))
    }

    @Test("on a 1× display a frame pixel is one point from the window origin")
    func screenOneX() {
        let window = WindowPlacement(origin: Point(x: 100, y: 200), backingScale: 1)

        let point = CoordinateMapping.screenPoint(framePixel: Point(x: 10, y: 20), window: window)

        #expect(point == Point(x: 110, y: 220))
    }

    @Test("on a 2× display two frame pixels make one point")
    func screenTwoX() {
        let window = WindowPlacement(origin: Point(x: 100, y: 200), backingScale: 2)

        let point = CoordinateMapping.screenPoint(framePixel: Point(x: 10, y: 20), window: window)

        #expect(point == Point(x: 105, y: 210))
    }

    @Test("a window on a display left of and above the main one keeps negative points")
    func negativeOrigin() {
        let window = WindowPlacement(origin: Point(x: -1440, y: -900), backingScale: 2)

        let point = CoordinateMapping.screenPoint(
            framePixel: Point(x: 100, y: 100), window: window)

        #expect(point == Point(x: -1390, y: -850))
    }

    @Test("a click at the letterboxed picture's centre lands on the window's centre")
    func endToEnd() throws {
        // A 400×300-point window on a 2× display has an 800×600 frame.
        let window = WindowPlacement(origin: Point(x: 200, y: 100), backingScale: 2)
        let frameSize = Size(width: 800, height: 600)
        // The pane's content starts below its title row.
        let pane = Rect(origin: Point(x: 0, y: 20), size: Size(width: 1000, height: 600))

        let shown = CoordinateMapping.letterbox(frameSize, in: pane)
        let centre = Point(
            x: shown.origin.x + shown.size.width / 2,
            y: shown.origin.y + shown.size.height / 2)
        let pixel = try #require(
            CoordinateMapping.framePixel(at: centre, picture: shown, frameSize: frameSize))
        let point = CoordinateMapping.screenPoint(framePixel: pixel, window: window)

        // Window origin plus half of 400×300 points.
        #expect(point == Point(x: 400, y: 250))
    }

    @Test("zero, negative and non-finite inputs give nothing or an empty rect, never a crash")
    func degenerateInputs() {
        let pixel = Point(x: 10, y: 20)
        let origin = Point(x: 100, y: 200)
        let area = Rect(origin: Point(x: 10, y: 20), size: Size(width: 100, height: 100))

        let zeroScale = WindowPlacement(origin: origin, backingScale: 0)
        let negativeScale = WindowPlacement(origin: origin, backingScale: -2)
        let nanScale = WindowPlacement(origin: origin, backingScale: .nan)
        #expect(CoordinateMapping.screenPoint(framePixel: pixel, window: zeroScale) == nil)
        #expect(CoordinateMapping.screenPoint(framePixel: pixel, window: negativeScale) == nil)
        #expect(CoordinateMapping.screenPoint(framePixel: pixel, window: nanScale) == nil)

        // Never a non-finite point, whichever input is at fault.
        let infiniteScale = WindowPlacement(origin: origin, backingScale: .infinity)
        let oneX = WindowPlacement(origin: origin, backingScale: 1)
        let nanPixel = Point(x: .nan, y: 20)
        #expect(CoordinateMapping.screenPoint(framePixel: pixel, window: infiniteScale) == nil)
        #expect(CoordinateMapping.screenPoint(framePixel: nanPixel, window: oneX) == nil)

        let noFrame = Size(width: 0, height: 0)
        let noPicture = Rect(origin: picture.origin, size: Size(width: 0, height: 0))
        let inside = Point(x: 300, y: 190)
        #expect(
            CoordinateMapping.framePixel(at: inside, picture: picture, frameSize: noFrame) == nil)
        #expect(
            CoordinateMapping.framePixel(at: inside, picture: noPicture, frameSize: frame) == nil)
        #expect(
            CoordinateMapping.framePixel(
                at: Point(x: .nan, y: 190), picture: picture, frameSize: frame) == nil)

        let empty = CoordinateMapping.letterbox(Size(width: 0, height: 0), in: area)
        #expect(empty == Rect(origin: area.origin, size: Size(width: 0, height: 0)))
        #expect(empty.isFinite)

        let inverted = Rect(origin: area.origin, size: Size(width: -100, height: 100))
        #expect(
            CoordinateMapping.letterbox(frame, in: inverted)
                == Rect(origin: area.origin, size: Size(width: 0, height: 0)))

        // A subnormal picture overflows the scale; a lost origin has no
        // finite place to put the empty rect, so it goes to (0, 0).
        let speck = Size(width: 1e-320, height: 1e-320)
        let lost = Rect(origin: Point(x: .nan, y: 20), size: area.size)
        #expect(
            CoordinateMapping.letterbox(speck, in: area)
                == Rect(origin: area.origin, size: Size(width: 0, height: 0)))
        #expect(
            CoordinateMapping.letterbox(frame, in: lost)
                == Rect(origin: Point(x: 0, y: 0), size: Size(width: 0, height: 0)))
    }
}
