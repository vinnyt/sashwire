/// Where a shared window sits on the Mac's screens.
public struct WindowPlacement: Equatable, Sendable {
    /// The window's top-left corner in global display points (Quartz: origin
    /// at the main display's top-left, y down). Displays left of or above
    /// the main display have negative coordinates.
    public let origin: Point

    /// Frame pixels per point: the capture's actual ratio, which need not be
    /// the display's backing factor (1 or 2).
    public let backingScale: Double

    /// Creates a placement from the window's global origin and backing scale.
    public init(origin: Point, backingScale: Double) {
        self.origin = origin
        self.backingScale = backingScale
    }
}

/// Maps a mouse position from the terminal to the Mac's screen.
///
/// ```
/// terminal pixel --framePixel--> frame pixel --screenPoint--> global point
///      (CLI)                       (wire)                       (app)
/// ```
///
/// The CLI letterboxes the window's frame inside its pane and maps clicks
/// to frame pixels; the app maps frame pixels to global display points.
public enum CoordinateMapping {
    /// Fits `picture` inside `area`, keeping its aspect ratio, centred.
    ///
    /// Returns a zero-size rect at `area.origin` when either size is zero,
    /// negative or not finite, or the fit overflows. The result is always
    /// finite: if `area.origin` is not, the empty rect sits at (0, 0).
    public static func letterbox(_ picture: Size, in area: Rect) -> Rect {
        let empty = Rect(origin: area.origin.isFinite ? area.origin : .zero, size: .zero)
        guard picture.hasArea, area.size.hasArea else {
            return empty
        }

        // The smaller ratio is the axis that touches the area's edges; the
        // other axis gets equal bars on both sides.
        let scale = min(area.size.width / picture.width, area.size.height / picture.height)
        let width = picture.width * scale
        let height = picture.height * scale
        let origin = Point(
            x: area.origin.x + (area.size.width - width) / 2,
            y: area.origin.y + (area.size.height - height) / 2)

        // A subnormal picture overflows `scale` even though every input is
        // finite; a non-finite origin makes the whole rect non-finite.
        let fitted = Rect(origin: origin, size: Size(width: width, height: height))
        return fitted.isFinite ? fitted : empty
    }

    /// Maps a terminal pixel to a pixel of the window's frame.
    ///
    /// `picture` is where the frame is drawn in the terminal (see
    /// `letterbox`). Returns nil for points outside the half-open rect
    /// `[minX, maxX) × [minY, maxY)`, such as the letterbox bars or the
    /// title row, and when either size is zero, negative or not finite.
    /// Points are never clamped to an edge.
    public static func framePixel(at point: Point, picture: Rect, frameSize: Size) -> Point? {
        guard picture.size.hasArea, frameSize.hasArea else {
            return nil
        }

        // NaN fails every comparison and infinities fall outside the range,
        // so non-finite points map to nothing too.
        let offsetX = point.x - picture.origin.x
        let offsetY = point.y - picture.origin.y
        guard offsetX >= 0, offsetX < picture.size.width,
            offsetY >= 0, offsetY < picture.size.height
        else {
            return nil
        }

        // Dividing first gives a fraction in [0, 1), which keeps the result
        // within the frame and finite.
        return Point(
            x: offsetX / picture.size.width * frameSize.width,
            y: offsetY / picture.size.height * frameSize.height)
    }

    /// Maps a frame pixel to a global display point: `origin + pixel / scale`.
    ///
    /// `framePixel` arrives over the wire and is not bounds-checked here: the
    /// caller must check it lies inside the frame before posting an event.
    /// `window.backingScale` is frame pixels per point: pass the capture's
    /// actual ratio, which need not be the screen's backing factor.
    ///
    /// Returns nil when the backing scale is zero, negative or not finite,
    /// or when the result would not be finite.
    public static func screenPoint(framePixel: Point, window: WindowPlacement) -> Point? {
        let scale = window.backingScale
        guard scale.isFinite, scale > 0 else {
            return nil
        }

        // A non-finite pixel or origin, or a tiny scale, gives a non-finite
        // point; never post an event there.
        let point = Point(
            x: window.origin.x + framePixel.x / scale,
            y: window.origin.y + framePixel.y / scale)
        return point.isFinite ? point : nil
    }
}
