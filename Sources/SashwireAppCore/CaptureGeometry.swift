import SashwireCore

/// Where and at what size a window is captured, and how capture's dirty
/// rects become a frame's.
public enum CaptureGeometry {
    /// Bytes a captured row may carry beyond its pixels, as padding.
    public static let rowPaddingAllowance = 64

    /// Bytes of a `frame` message before its dirty rects: the type byte
    /// and the 26-byte frame header.
    public static let frameOverheadBytes = 27

    /// Bytes of one dirty rect in a `frame` message.
    public static let rectBytes = 16

    /// Most pixel bytes a frame may carry so that, with its header and
    /// `WireLimits.maxDirtyRects` dirty rects, it still fits
    /// `WireLimits.maxFrameBytes`: 67,092,453.
    public static let maxPixelBytes =
        WireLimits.maxFrameBytes - frameOverheadBytes - rectBytes * WireLimits.maxDirtyRects

    // The largest frame, `WireLimits.maxFrameDimension` on each side.
    private static let largestFrame = PixelSize(
        width: WireLimits.maxFrameDimension, height: WireLimits.maxFrameDimension)

    // Largest side, in pixels, `outputSize` accepts. Two such sides
    // multiply to less than `Int.max`, so its arithmetic can't overflow.
    private static let maxInputSide = Int(Int32.max)

    // Frame coordinates are `UInt32`s; a dirty rect component beyond this
    // is garbage, so the damage it stands for is unknown.
    private static let plausibleCoordinates = -Double(UInt32.max)...Double(UInt32.max)

    /// How to capture a window at `window` (global points) into a `pane`,
    /// with `sheets`, the sheets and menus shown with it, if any.
    ///
    /// The window is captured on the display showing the largest part of
    /// it (on a tie, the first in `displays`), cropped to that display.
    /// Displays whose frame isn't finite or has no area, or whose scale
    /// isn't finite and positive, are skipped. `sheets` widen the crop to
    /// the smallest rect covering the window and the sheets, still cut to
    /// the window's display; one whose frame isn't finite or has no area
    /// is ignored.
    /// The crop in display pixels (points × scale, rounded down) is fitted
    /// with `outputSize(sourcePixels:fitting:)`.
    ///
    /// Nil when the window's frame isn't finite or has no area, it is on
    /// no display, or no output size fits.
    public static func configuration(
        window: Rect,
        displays: [DisplayInfo],
        pane: PixelSize,
        including sheets: [Rect] = []
    ) -> CaptureConfig? {
        guard hasFiniteArea(window), let best = largestOverlap(window, displays) else {
            return nil
        }

        let crop = widened(best.crop, to: window, and: sheets, within: best.display.frame)
        guard let source = pixels(of: crop.size, scale: best.display.scale),
            let output = outputSize(sourcePixels: source, fitting: pane)
        else {
            return nil
        }

        let displayOrigin = best.display.frame.origin
        let local = Point(x: crop.origin.x - displayOrigin.x, y: crop.origin.y - displayOrigin.y)
        return CaptureConfig(
            displayID: best.display.id,
            sourceRect: Rect(origin: local, size: crop.size),
            outputSize: output
        )
    }

    /// How to capture the shared window's Open or Save panel, whose frames
    /// (with any sheet on it, and its menus reaching past it) are `panel`,
    /// in global points, while the window is at `window`.
    ///
    /// The panel is cropped to the smallest rect covering its usable
    /// frames, cut to the window's display (as `configuration` places the
    /// window). The picture is a canvas the size of the window's crop,
    /// grown on either side to fit the panel's crop, fitted to the pane
    /// with `outputSize(sourcePixels:fitting:)`; the panel is captured at
    /// the canvas's scale and centred on it, rounded down:
    ///
    /// ```
    /// panel output = panel pixels × canvas output / canvas pixels
    /// left = (canvas output width − panel output width) / 2
    /// ```
    ///
    /// The configuration captures every window of the app; the caller
    /// filters it to the panel's. Nil when the window can't be placed, no
    /// frame of the panel is usable, or none is on the window's display.
    static func panelConfiguration(
        panel: [Rect], over window: Rect, displays: [DisplayInfo], pane: PixelSize
    ) -> CaptureConfig? {
        let usable = panel.filter(hasFiniteArea)
        guard let first = usable.first, let placed = largestOverlap(window, displays),
            let crop = overlap(usable.reduce(first, covering), placed.display.frame)
        else {
            return nil
        }

        let canvasSize = Size(
            width: max(placed.crop.size.width, crop.size.width),
            height: max(placed.crop.size.height, crop.size.height))
        let scale = placed.display.scale
        guard let canvasPixels = pixels(of: canvasSize, scale: scale),
            let panelPixels = pixels(of: crop.size, scale: scale),
            let canvas = outputSize(sourcePixels: canvasPixels, fitting: pane)
        else {
            return nil
        }

        // At most the canvas on each side, since the panel's pixels are at
        // most the canvas's; at least 1.
        let output = PixelSize(
            width: max(panelPixels.width * canvas.width / canvasPixels.width, 1),
            height: max(panelPixels.height * canvas.height / canvasPixels.height, 1))
        let displayOrigin = placed.display.frame.origin
        let local = Point(x: crop.origin.x - displayOrigin.x, y: crop.origin.y - displayOrigin.y)
        return CaptureConfig(
            displayID: placed.display.id,
            sourceRect: Rect(origin: local, size: crop.size),
            outputSize: output, filter: .app(excluding: []),
            panel: PanelPicture(
                canvas: canvas, left: (canvas.width - output.width) / 2,
                top: (canvas.height - output.height) / 2)
        )
    }

    /// The ID of the usable display showing the largest part of `frame`
    /// (on a tie, the first in `displays`), as `configuration` places a
    /// window; nil when `frame` isn't finite or has no area, or no display
    /// shows any of it.
    static func displayID(showingMost frame: Rect, among displays: [DisplayInfo]) -> UInt32? {
        guard hasFiniteArea(frame) else {
            return nil
        }
        return largestOverlap(frame, displays)?.display.id
    }

    /// The size to capture `sourcePixels` at for a `pane`, in integer
    /// arithmetic: never upscaled; fitted in the pane keeping the aspect
    /// ratio, then likewise in `WireLimits.maxFrameDimension` on each side;
    /// then, while a frame of that size with `rowPaddingAllowance` bytes of
    /// padding per row is over `maxPixelBytes`, one row shorter at the
    /// source's ratio. Each side is at least 1.
    ///
    /// For example, 2880 × 1800 in an 800 × 460 pane is 736 × 460.
    ///
    /// Nil unless each side of both sizes is 1 to `Int32.max`.
    public static func outputSize(sourcePixels source: PixelSize, fitting pane: PixelSize)
        -> PixelSize?
    {
        guard isMeasurable(source), isMeasurable(pane) else {
            return nil
        }

        let fitted = scaledDown(scaledDown(source, toFit: pane), toFit: largestFrame)
        return withinFrameBudget(fitted, ratio: source)
    }

    /// `rects`, in frame pixels, as a frame's dirty rects: rounded outward
    /// to whole pixels and clamped to the `frameWidth` × `frameHeight`
    /// frame. Rects with no width or height, or outside the frame, are
    /// dropped. One rect covering the whole frame replaces them all when
    /// any has a NaN, infinite or absurd component (the damage is unknown)
    /// or there are more than `WireLimits.maxDirtyRects`.
    public static func dirtyRects(
        _ rects: [Rect],
        frameWidth: UInt32,
        frameHeight: UInt32
    ) -> [PixelRect] {
        let wholeFrame = [PixelRect(x: 0, y: 0, width: frameWidth, height: frameHeight)]
        guard rects.allSatisfy(isPlausible) else {
            return wholeFrame
        }

        let pixelRects = rects.compactMap { rect in
            pixelRect(covering: rect, frameWidth: frameWidth, frameHeight: frameHeight)
        }
        guard pixelRects.count <= WireLimits.maxDirtyRects else {
            return wholeFrame
        }

        return pixelRects
    }

    // MARK: - Configuration

    private static func hasFiniteArea(_ rect: Rect) -> Bool {
        rect.origin.x.isFinite && rect.origin.y.isFinite && rect.size.width.isFinite
            && rect.size.height.isFinite && rect.size.width > 0 && rect.size.height > 0
    }

    private static func isUsable(_ display: DisplayInfo) -> Bool {
        hasFiniteArea(display.frame) && display.scale.isFinite && display.scale > 0
    }

    // The usable display showing the largest part of `window`, and that
    // part.
    private static func largestOverlap(_ window: Rect, _ displays: [DisplayInfo])
        -> (display: DisplayInfo, crop: Rect)?
    {
        var best: (display: DisplayInfo, crop: Rect)?
        for display in displays where isUsable(display) {
            guard let crop = overlap(window, display.frame) else {
                continue
            }

            if let current = best, area(current.crop) >= area(crop) {
                continue
            }
            best = (display, crop)
        }
        return best
    }

    // The part of `first` inside `second`, or nil when none is.
    private static func overlap(_ first: Rect, _ second: Rect) -> Rect? {
        let left = max(first.origin.x, second.origin.x)
        let top = max(first.origin.y, second.origin.y)
        let right = min(first.origin.x + first.size.width, second.origin.x + second.size.width)
        let bottom = min(first.origin.y + first.size.height, second.origin.y + second.size.height)
        guard right > left, bottom > top else {
            return nil
        }

        return Rect(
            origin: Point(x: left, y: top), size: Size(width: right - left, height: bottom - top))
    }

    private static func area(_ rect: Rect) -> Double {
        rect.size.width * rect.size.height
    }

    // `crop`, the part of `window` on its display, widened to the part of
    // the smallest rect covering `window` and `sheets` on that display
    // (`displayFrame`). `crop` itself when no sheet is usable.
    private static func widened(
        _ crop: Rect, to window: Rect, and sheets: [Rect], within displayFrame: Rect
    ) -> Rect {
        let usable = sheets.filter(hasFiniteArea)
        guard !usable.isEmpty else {
            return crop
        }

        let covering = usable.reduce(window, covering)

        // The covering rect contains `crop`, which is on the display, so
        // they overlap; `crop` stays as a fallback all the same.
        return overlap(covering, displayFrame) ?? crop
    }

    // The smallest rect covering `first` and `second`.
    private static func covering(_ first: Rect, _ second: Rect) -> Rect {
        let left = min(first.origin.x, second.origin.x)
        let top = min(first.origin.y, second.origin.y)
        let right = max(first.origin.x + first.size.width, second.origin.x + second.size.width)
        let bottom = max(first.origin.y + first.size.height, second.origin.y + second.size.height)
        return Rect(
            origin: Point(x: left, y: top), size: Size(width: right - left, height: bottom - top))
    }

    // `size` points at `scale` pixels per point, rounded down. Nil unless
    // each side comes to 0 to `maxInputSide` pixels.
    private static func pixels(of size: Size, scale: Double) -> PixelSize? {
        let width = (size.width * scale).rounded(.down)
        let height = (size.height * scale).rounded(.down)
        let measurable = 0...Double(maxInputSide)
        guard measurable.contains(width), measurable.contains(height) else {
            return nil
        }

        return PixelSize(width: Int(width), height: Int(height))
    }

    // MARK: - Output size

    private static func isMeasurable(_ size: PixelSize) -> Bool {
        let sides = 1...maxInputSide
        return sides.contains(size.width) && sides.contains(size.height)
    }

    // `size`, or when it is larger than `box` on either side, `size`
    // scaled down to fit `box` keeping its aspect ratio, rounded down.
    private static func scaledDown(_ size: PixelSize, toFit box: PixelSize) -> PixelSize {
        if size.width <= box.width && size.height <= box.height {
            return size
        }

        if size.width * box.height <= size.height * box.width {
            return PixelSize(width: size.width * box.height / size.height, height: box.height)
        }
        return PixelSize(width: box.width, height: size.height * box.width / size.width)
    }

    // `size`, a row shorter at a time at `ratio`'s aspect ratio until a
    // frame of it fits `maxPixelBytes`; each side at least 1.
    private static func withinFrameBudget(_ size: PixelSize, ratio: PixelSize) -> PixelSize {
        var width = size.width
        var height = size.height
        while (width * Frame.bytesPerPixel + rowPaddingAllowance) * height > maxPixelBytes {
            height -= 1
            width = ratio.width * height / ratio.height
        }
        return PixelSize(width: max(width, 1), height: max(height, 1))
    }

    // MARK: - Dirty rects

    // Whether every component of `rect` is a plausible coordinate.
    private static func isPlausible(_ rect: Rect) -> Bool {
        let components = [rect.origin.x, rect.origin.y, rect.size.width, rect.size.height]
        return components.allSatisfy { plausibleCoordinates.contains($0) }
    }

    // The pixels a plausible `rect` touches, rounded outward and clamped
    // to the frame. Nil when it has no width or height, checked before
    // rounding (rounding would widen it to a pixel), or no pixel is left.
    private static func pixelRect(covering rect: Rect, frameWidth: UInt32, frameHeight: UInt32)
        -> PixelRect?
    {
        guard rect.size.width > 0, rect.size.height > 0 else {
            return nil
        }

        let left = clamped(rect.origin.x.rounded(.down), to: frameWidth)
        let right = clamped((rect.origin.x + rect.size.width).rounded(.up), to: frameWidth)
        let top = clamped(rect.origin.y.rounded(.down), to: frameHeight)
        let bottom = clamped((rect.origin.y + rect.size.height).rounded(.up), to: frameHeight)
        guard right > left, bottom > top else {
            return nil
        }

        return PixelRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    // `value`, a whole and plausible coordinate, limited to 0...`limit`.
    private static func clamped(_ value: Double, to limit: UInt32) -> UInt32 {
        UInt32(min(max(value, 0), Double(limit)))
    }
}
