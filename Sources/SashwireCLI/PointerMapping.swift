import SashwireCore

/// Where the shown window's picture is in the terminal, and the unit of
/// the terminal's mouse reports over it.
struct PointerGeometry: Equatable, Sendable {
    /// The drawn picture, in terminal pixels: the placement's whole cells,
    /// which Kitty stretches the frame over.
    let picture: Rect

    /// The frame's size, in pixels.
    let frameSize: Size

    /// The unit of the positions in mouse reports.
    let encoding: MouseEncoding

    /// One cell's size, in pixels.
    let cell: CellSize

    /// The geometry of a `frameWidth` × `frameHeight` pixel frame drawn
    /// over `placement`, in cells of `cell`, with mouse reports in
    /// `encoding`. `nil` when the frame or the cell has no pixels on a
    /// side.
    init?(
        placement: Placement, cell: CellSize, frameWidth: Int, frameHeight: Int,
        encoding: MouseEncoding
    ) {
        guard frameWidth > 0, frameHeight > 0, cell.width > 0, cell.height > 0 else {
            return nil
        }

        // In `Double`, so no product of cells and pixels can overflow.
        let width = Double(cell.width)
        let height = Double(cell.height)
        self.picture = Rect(
            origin: Point(x: Double(placement.column) * width, y: Double(placement.row) * height),
            size: Size(
                width: Double(placement.columns) * width,
                height: Double(placement.rows) * height))
        self.frameSize = Size(width: Double(frameWidth), height: Double(frameHeight))
        self.encoding = encoding
        self.cell = cell
    }
}

/// Maps a mouse report's position to a pixel of the shown window's frame.
///
/// ```
/// report (pixels or cells) --terminalPixel--> terminal pixel
///                          --framePixel-->    frame pixel (wire)
/// ```
enum PointerMapping {
    /// The terminal pixel a report at `x`, `y` points at. Pixel reports
    /// (SGR-pixel) are 0-based device pixels, taken as they are. Cell
    /// reports are 1-based and point at the cell's centre; 0, which a
    /// terminal shouldn't send, counts as 1.
    static func terminalPixel(x: Int, y: Int, in geometry: PointerGeometry) -> Point {
        switch geometry.encoding {
        case .pixels:
            return Point(x: Double(x), y: Double(y))
        case .cells:
            return Point(
                x: centre(ofCell: x, side: geometry.cell.width),
                y: centre(ofCell: y, side: geometry.cell.height))
        }
    }

    /// The frame pixel a report at `x`, `y` points at.
    ///
    /// With `.inside`, `nil` outside the picture: the title row and the
    /// letterbox bars. With `.toEdge`, a point outside is first moved to
    /// the picture's nearest pixel, `[minX, maxX − 1] × [minY, maxY − 1]`,
    /// so a release or drag that leaves the pane still lands on the frame.
    static func framePixel(
        x: Int, y: Int, in geometry: PointerGeometry, clamp: EdgeClamp
    ) -> Point? {
        let point = terminalPixel(x: x, y: y, in: geometry)
        let picture = geometry.picture
        let target: Point
        switch clamp {
        case .inside:
            target = point
        case .toEdge:
            target = Point(
                x: nearest(point.x, from: picture.origin.x, length: picture.size.width),
                y: nearest(point.y, from: picture.origin.y, length: picture.size.height))
        }
        return CoordinateMapping.framePixel(
            at: target, picture: picture, frameSize: geometry.frameSize)
    }

    /// The pixel at the centre of 1-based cell `number`, along an axis
    /// whose cells are `side` pixels long. Cell 1 spans `[0, side)`.
    private static func centre(ofCell number: Int, side: Int) -> Double {
        (Double(max(number, 1) - 1) + 0.5) * Double(side)
    }

    /// `value` limited to the pixels of a span `length` pixels long from
    /// `start`: `[start, start + length − 1]`.
    private static func nearest(_ value: Double, from start: Double, length: Double) -> Double {
        min(max(value, start), start + length - 1)
    }
}
