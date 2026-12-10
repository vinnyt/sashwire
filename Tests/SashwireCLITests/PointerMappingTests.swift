import SashwireCore
import Testing

@testable import SashwireCLI

@Suite("Pointer mapping")
struct PointerMappingTests {
    // A 16 × 10 frame drawn over 74 × 23 cells of 10 × 20 pixels, from
    // column 3 and row 1: the picture is pixels (30, 20) to (770, 480),
    // each frame pixel 46.25 terminal pixels wide and 46 tall.
    private static let placement = Placement(column: 3, row: 1, columns: 74, rows: 23)
    private static let cell = CellSize(width: 10, height: 20)

    private static func geometry(_ encoding: MouseEncoding = .pixels) throws -> PointerGeometry {
        try #require(
            PointerGeometry(
                placement: placement, cell: cell, frameWidth: 16, frameHeight: 10,
                encoding: encoding))
    }

    @Test("the picture is the placement's whole cells, in pixels")
    func pictureFromPlacement() throws {
        let geometry = try Self.geometry()

        #expect(
            geometry.picture
                == Rect(origin: Point(x: 30, y: 20), size: Size(width: 740, height: 460)))
        #expect(geometry.frameSize == Size(width: 16, height: 10))
        #expect(geometry.encoding == .pixels)
        #expect(geometry.cell == Self.cell)
    }

    @Test(
        "a frame or cell with no pixels on a side gives no geometry",
        arguments: [
            ((0, 10), CellSize(width: 10, height: 20)),
            ((16, 0), CellSize(width: 10, height: 20)),
            ((16, 10), CellSize(width: 0, height: 20)),
            ((16, 10), CellSize(width: 10, height: 0)),
        ] as [((Int, Int), CellSize)]
    )
    func noPixelsNoGeometry(frame: (width: Int, height: Int), cell: CellSize) {
        let geometry = PointerGeometry(
            placement: Self.placement, cell: cell, frameWidth: frame.width,
            frameHeight: frame.height, encoding: .pixels)

        #expect(geometry == nil)
    }

    @Test("pixel reports are terminal pixels as reported")
    func pixelsAsReported() throws {
        let point = PointerMapping.terminalPixel(x: 400, y: 250, in: try Self.geometry())

        #expect(point == Point(x: 400, y: 250))
    }

    @Test(
        "cell reports, 1-based, point at the cell's centre; 0 counts as 1",
        arguments: [
            ((41, 13), Point(x: 405, y: 250)),
            ((0, 0), Point(x: 5, y: 10)),
        ] as [((Int, Int), Point)]
    )
    func cellsToCentre(report: (x: Int, y: Int), expected: Point) throws {
        let point = PointerMapping.terminalPixel(
            x: report.x, y: report.y, in: try Self.geometry(.cells))

        #expect(point == expected)
    }

    @Test("a pixel inside the picture maps to its frame pixel")
    func insidePicture() throws {
        let pixel = PointerMapping.framePixel(
            x: 400, y: 250, in: try Self.geometry(), clamp: .inside)

        #expect(pixel == Point(x: 8, y: 5))
    }

    @Test("a cell report maps to the frame through the cell's centre")
    func cellReportToFrame() throws {
        // Cell (41, 13) is pixel (405, 250): 375 and 230 into the picture.
        let pixel = PointerMapping.framePixel(
            x: 41, y: 13, in: try Self.geometry(.cells), clamp: .inside)

        #expect(pixel == Point(x: 375.0 / 740.0 * 16.0, y: 5))
    }

    @Test(
        "a point outside the picture is dropped",
        arguments: [
            (10, 10),  // the title row
            (29, 250),  // the left letterbox bar
            (770, 250),  // just past the right edge
        ]
    )
    func outsideDropped(x: Int, y: Int) throws {
        let pixel = PointerMapping.framePixel(x: x, y: y, in: try Self.geometry(), clamp: .inside)

        #expect(pixel == nil)
    }

    @Test(
        "clamped to the edge, a point outside moves to the picture's nearest pixel",
        arguments: [
            ((1000, 600), Point(x: 739.0 / 740.0 * 16.0, y: 459.0 / 460.0 * 10.0)),
            ((0, 0), Point(x: 0, y: 0)),
            ((400, 250), Point(x: 8, y: 5)),
        ] as [((Int, Int), Point)]
    )
    func clampedToEdge(report: (x: Int, y: Int), expected: Point) throws {
        let pixel = PointerMapping.framePixel(
            x: report.x, y: report.y, in: try Self.geometry(), clamp: .toEdge)

        #expect(pixel == expected)
    }

    @Test(
        "clamped to the edge, a cell report outside moves to the picture's nearest pixel",
        arguments: [
            // Cell (200, 100) is pixel (1995, 1990): past the bottom-right corner.
            ((200, 100), Point(x: 739.0 / 740.0 * 16.0, y: 459.0 / 460.0 * 10.0)),
            // Cell (1, 1) is pixel (5, 10): above and left of the picture.
            ((1, 1), Point(x: 0, y: 0)),
        ] as [((Int, Int), Point)]
    )
    func cellsClampedToEdge(report: (x: Int, y: Int), expected: Point) throws {
        let pixel = PointerMapping.framePixel(
            x: report.x, y: report.y, in: try Self.geometry(.cells), clamp: .toEdge)

        #expect(pixel == expected)
    }

    @Test(
        "the largest coordinates are outside: dropped, or clamped to the far corner",
        arguments: [MouseEncoding.pixels, .cells]
    )
    func largestCoordinates(encoding: MouseEncoding) throws {
        let geometry = try Self.geometry(encoding)
        let corner = Point(x: 739.0 / 740.0 * 16.0, y: 459.0 / 460.0 * 10.0)

        #expect(PointerMapping.framePixel(x: .max, y: .max, in: geometry, clamp: .inside) == nil)
        #expect(
            PointerMapping.framePixel(x: .max, y: .max, in: geometry, clamp: .toEdge) == corner)
    }
}
