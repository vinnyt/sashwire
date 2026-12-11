import SashwireCore

/// Where a shared window goes to fill its pane, in global points: as many
/// points as the pane has pixels at the display's scale, so the window is
/// captured pixel for pixel, but no larger than the part of the display
/// windows go in (`DisplayInfo.visibleFrame`) on either side; moved only
/// as far as it must to lie inside that part.
///
/// ```
/// size   = pane pixels / scale, at most the visible frame's size
/// origin = the window's, moved in just far enough to fit
/// ```
///
/// For example, an 800 × 460 pane on a 2× display is 400 × 230 points.
/// An odd number of pixels gives a half point, which a 2× display shows.
enum PaneFit {
    /// The frame for the window at `window` shown in `pane` on `display`.
    /// Nil when the pane has no pixels on a side, the display's scale
    /// isn't finite and positive, its visible frame isn't finite or has no
    /// area, or `window`'s origin isn't finite.
    static func frame(for pane: PixelSize, window: Rect, on display: DisplayInfo) -> Rect? {
        let scale = display.scale
        let visible = display.visibleFrame.size
        guard pane.width > 0, pane.height > 0, scale.isFinite, scale > 0 else {
            return nil
        }

        let size = Size(
            width: min(Double(pane.width) / scale, visible.width),
            height: min(Double(pane.height) / scale, visible.height))
        return placed(Rect(origin: window.origin, size: size), on: display)
    }

    /// `frame` moved as little as it can to lie inside `display`'s visible
    /// frame. On a side where it is larger, its left or top edge goes to
    /// the visible frame's. Nil when `frame` or the visible frame isn't
    /// finite, or the visible frame has no area.
    static func placed(_ frame: Rect, on display: DisplayInfo) -> Rect? {
        let visible = display.visibleFrame
        guard isFinite(frame), isFinite(visible), visible.size.width > 0,
            visible.size.height > 0
        else {
            return nil
        }

        let x = kept(
            frame.origin.x, length: frame.size.width, from: visible.origin.x,
            span: visible.size.width)
        let y = kept(
            frame.origin.y, length: frame.size.height, from: visible.origin.y,
            span: visible.size.height)
        return Rect(origin: Point(x: x, y: y), size: frame.size)
    }

    // `start`, moved as little as it can so that `length` from it lies in
    // the `span` from `low`; `low` when it is longer than `span`.
    private static func kept(_ start: Double, length: Double, from low: Double, span: Double)
        -> Double
    {
        max(min(start, low + span - length), low)
    }

    private static func isFinite(_ rect: Rect) -> Bool {
        rect.origin.x.isFinite && rect.origin.y.isFinite && rect.size.width.isFinite
            && rect.size.height.isFinite
    }
}
