import SashwireCore

/// What the picture a share sends shows.
enum PictureContent: Equatable, Sendable {
    /// The shared window, with any sheet on it.
    case window

    /// The shared window's Open or Save panel over a backdrop of the
    /// window (`SharePicture`).
    case panel
}

/// Maps a shared window's frame pixels to global display points.
///
/// ```
/// global = display.origin + sourceRect.origin + pixel × sourceRect.size / frameSize
/// ```
///
/// Each axis has its own ratio, because a frame's sides are rounded
/// separately. `frameSize` is the size of the last frame sent, or the
/// picture's size before any. The display's frame is read when the share
/// starts; rearranging displays during a share isn't followed.
///
/// While the picture shows an Open or Save panel, only the panel's place
/// in it maps, to the panel's real position (`sourceRect`): `pixel` is
/// first made relative to that place, scaled to the frame, and the place's
/// size stands for `frameSize`. A pixel on the backdrop maps to nothing,
/// or with `.toEdge`, to the panel's nearest edge.
///
/// Every point is then kept `displayEdgeInset` inside the display, so a
/// press, drag or scroll never reaches a hot corner, the auto-hidden Dock
/// or the menu bar.
struct ShareGeometry: Equatable, Sendable {
    /// How far, in points, every mapped point stays inside each side of
    /// the display.
    static let displayEdgeInset = 2.0

    /// The captured display's frame, in global points.
    let display: Rect

    /// The part of the display captured, in display-local points.
    private(set) var sourceRect: Rect

    /// The size of the frames the CLI maps its pointer into.
    private(set) var frameSize: PixelSize

    /// How a captured panel is drawn into the picture; nil while the
    /// picture is the captured frames.
    private var panel: PanelPicture?

    /// The size of the captured frames.
    private var capturedSize: PixelSize

    /// The windows of the app the capture leaves out: the picture shows
    /// something else where they lie.
    private(set) var leftOut: [UInt32]

    /// The mapping for a capture of `config` on the display whose frame
    /// is `display`.
    init(display: Rect, config: CaptureConfig) {
        self.display = display
        self.sourceRect = config.sourceRect
        self.frameSize = config.panel?.canvas ?? config.outputSize
        self.panel = config.panel
        self.capturedSize = config.outputSize
        self.leftOut = Self.leftOut(by: config)
    }

    /// What the picture shows.
    var content: PictureContent {
        panel == nil ? .window : .panel
    }

    /// Follows a new capture configuration: its crop, panel and the
    /// windows it leaves out, and its picture's size until a frame of it
    /// is sent.
    mutating func reconfigure(_ config: CaptureConfig) {
        sourceRect = config.sourceRect
        frameSize = config.panel?.canvas ?? config.outputSize
        panel = config.panel
        capturedSize = config.outputSize
        leftOut = Self.leftOut(by: config)
    }

    // The windows `config`'s filter leaves out.
    private static func leftOut(by config: CaptureConfig) -> [UInt32] {
        switch config.filter {
        case .app(let excluding):
            excluding
        }
    }

    /// Records the size of a frame about to be sent.
    mutating func noteFrame(width: Int, height: Int) {
        frameSize = PixelSize(width: width, height: height)
    }

    /// The global point of frame pixel `pixel`.
    ///
    /// With `.inside`, `nil` unless `0 ≤ pixel < frameSize` on both axes;
    /// with `.toEdge`, each coordinate is first limited to
    /// `[0, side − 1]`. The result is kept `displayEdgeInset` inside the
    /// display. Also `nil` for a pixel, display or result that isn't
    /// finite, or a frame with no pixels on a side.
    func screenPoint(_ pixel: Point, clamp: EdgeClamp) -> Point? {
        let place = cropPlace()
        guard
            let x = Self.offset(
                pixel.x, side: Double(frameSize.width), from: place.origin.x,
                length: place.size.width, clamp: clamp),
            let y = Self.offset(
                pixel.y, side: Double(frameSize.height), from: place.origin.y,
                length: place.size.height, clamp: clamp)
        else {
            return nil
        }

        // The crop's top-left corner in global points.
        let left = display.origin.x + sourceRect.origin.x
        let top = display.origin.y + sourceRect.origin.y
        let point = Point(
            x: left + x * sourceRect.size.width / place.size.width,
            y: top + y * sourceRect.size.height / place.size.height)

        // A huge origin or crop overflows; never post an event there.
        guard point.x.isFinite, point.y.isFinite,
            let insetX = Self.inset(point.x, from: display.origin.x, length: display.size.width),
            let insetY = Self.inset(point.y, from: display.origin.y, length: display.size.height)
        else {
            return nil
        }
        return Point(x: insetX, y: insetY)
    }

    /// `value` kept `displayEdgeInset` inside the span `length` points
    /// long from `start`; `nil` when the span's ends aren't finite.
    private static func inset(_ value: Double, from start: Double, length: Double) -> Double? {
        let lowest = start + displayEdgeInset
        let highest = start + length - displayEdgeInset
        guard lowest.isFinite, highest.isFinite else {
            return nil
        }
        return min(max(value, lowest), highest)
    }

    /// Where the crop is drawn in the frame, in frame pixels: the whole
    /// frame, or the panel's place in the picture, scaled from the canvas
    /// to the frame.
    private func cropPlace() -> Rect {
        let width = Double(frameSize.width)
        let height = Double(frameSize.height)
        guard let panel else {
            return Rect(origin: Point(x: 0, y: 0), size: Size(width: width, height: height))
        }

        let scaleX = width / Double(panel.canvas.width)
        let scaleY = height / Double(panel.canvas.height)
        return Rect(
            origin: Point(x: Double(panel.left) * scaleX, y: Double(panel.top) * scaleY),
            size: Size(
                width: Double(capturedSize.width) * scaleX,
                height: Double(capturedSize.height) * scaleY))
    }

    /// `value`, a pixel along a frame side `side` pixels long, as an offset
    /// into the span `length` pixels long from `start` where the crop is
    /// drawn; each step checked or clamped by `clamp`.
    private static func offset(
        _ value: Double, side: Double, from start: Double, length: Double, clamp: EdgeClamp
    ) -> Double? {
        offset(value, side: side, clamp: clamp).flatMap { inFrame in
            offset(inFrame - start, side: length, clamp: clamp)
        }
    }

    /// `value` as a pixel offset along a side `side` pixels long: checked
    /// or clamped by `clamp` (to its last whole pixel); `nil` when either
    /// isn't finite or the side is empty.
    private static func offset(_ value: Double, side: Double, clamp: EdgeClamp) -> Double? {
        guard value.isFinite, side.isFinite, side > 0 else {
            return nil
        }

        switch clamp {
        case .inside:
            return value >= 0 && value < side ? value : nil
        case .toEdge:
            return min(max(value, 0), max(side - 1, 0))
        }
    }
}
