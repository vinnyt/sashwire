import SashwireCore

// Where the drag helper goes. Every frame and origin here is in AppKit
// space (points, bottom-left origin of the primary screen, y up), except
// the window-list bounds `appKitFrame` converts.
//
// Beside the anchor (the largest System Settings window, else the setup
// window): right if the helper fits there, else left, else flush with the
// screen's right edge; its top level with the anchor's top. It stays
// inside the visible frame of the screen holding the anchor's centre,
// else the screen the anchor overlaps most, else the first screen.
//
//          ┌─ screen ──────────────────────────────┐
//          │   ┌─ anchor ──────────┐ gap ┌───────┐ │
//          │   │                   │ ←→  │helper │ │
//          │   │                   │     └───────┘ │
//          │   └───────────────────┘               │
//          └───────────────────────────────────────┘
enum HelperPlacement {
    // Points between the helper and its anchor, or the screen's corner.
    static let gap = 12.0

    // `bounds` from the window list (top-left origin, y down, measured from
    // the primary screen's top) as an AppKit frame (bottom-left, y up).
    static func appKitFrame(_ bounds: Rect, primaryHeight: Double) -> Rect {
        let bottom = primaryHeight - bounds.origin.y - bounds.size.height
        return Rect(origin: Point(x: bounds.origin.x, y: bottom), size: bounds.size)
    }

    // The largest of System Settings' windows, else the setup window, else
    // nil. Both in the same space; area doesn't depend on which.
    static func anchor(settings: [Rect], setupWindow: Rect?) -> Rect? {
        settings.max { $0.area < $1.area } ?? setupWindow
    }

    // The helper's bottom-left corner for a helper of `size`. With no
    // anchor, the first screen's top-right corner, `gap` in from each edge;
    // with no screens, (0, 0).
    static func origin(size: Size, anchor: Rect?, layout: ScreenLayout) -> Point {
        guard let first = layout.visibleFrames.first else {
            return Point(x: 0, y: 0)
        }

        guard let anchor else {
            return Point(
                x: first.maxX - size.width - gap, y: first.maxY - size.height - gap)
        }

        let display = screen(holding: anchor, in: layout.visibleFrames) ?? first
        return Point(
            x: across(size.width, beside: anchor, on: display),
            y: topAligned(size.height, with: anchor, on: display)
        )
    }

    // The screen holding `anchor`'s centre, else the one it overlaps most;
    // nil when it is on none.
    private static func screen(holding anchor: Rect, in screens: [Rect]) -> Rect? {
        if let holder = screens.first(where: { $0.contains(anchor.centre) }) {
            return holder
        }

        let most = screens.max { $0.overlap(with: anchor) < $1.overlap(with: anchor) }
        guard let most, most.overlap(with: anchor) > 0 else {
            return nil
        }

        return most
    }

    // The helper's left edge: right of `anchor` if it fits on `screen`, else
    // left of it, else flush with the screen's right edge (its left edge
    // when the screen is narrower than the helper).
    private static func across(_ width: Double, beside anchor: Rect, on screen: Rect) -> Double {
        let right = anchor.maxX + gap
        if fits(right, width, on: screen) {
            return right
        }

        let left = anchor.minX - gap - width
        if fits(left, width, on: screen) {
            return left
        }

        return max(screen.minX, screen.maxX - width)
    }

    private static func fits(_ left: Double, _ width: Double, on screen: Rect) -> Bool {
        left >= screen.minX && left + width <= screen.maxX
    }

    // The helper's bottom edge: its top level with `anchor`'s top, kept on
    // `screen`. On a screen shorter than the helper, its top (title bar
    // and close button) stays on screen.
    private static func topAligned(_ height: Double, with anchor: Rect, on screen: Rect)
        -> Double
    {
        let bottom = anchor.maxY - height
        return min(max(bottom, screen.minY), screen.maxY - height)
    }
}

// Where the setup window goes when other windows cover it.
extension HelperPlacement {
    // The nearest place on `window`'s screen that `others` leave clear,
    // else the one they cover least; nil when `window` is best where it is.
    // Places are beside, above and below each of `others`, and along the
    // screen's edges, `gap` away.
    static func clearOrigin(of window: Rect, avoiding others: [Rect], layout: ScreenLayout)
        -> Point?
    {
        let covered = coverage(of: window, by: others)
        guard covered > 0, let first = layout.visibleFrames.first else {
            return nil
        }

        let display = screen(holding: window, in: layout.visibleFrames) ?? first
        let size = window.size
        let lefts =
            [window.minX, display.minX + gap, display.maxX - gap - size.width]
            + others.flatMap { [$0.minX - gap - size.width, $0.maxX + gap] }
        let bottoms =
            [window.minY, display.minY + gap, display.maxY - gap - size.height]
            + others.flatMap { [$0.minY - gap - size.height, $0.maxY + gap] }

        let places = lefts.flatMap { left in
            bottoms.map { Rect(origin: Point(x: left, y: $0), size: size) }
        }
        let ranked = places.filter(display.holds).map { place in
            (
                covered: coverage(of: place, by: others), distance: window.distance(to: place),
                origin: place.origin
            )
        }
        let best = ranked.min { ($0.covered, $0.distance) < ($1.covered, $1.distance) }
        guard let best, best.covered < covered else {
            return nil
        }

        return best.origin
    }

    // How much of `window` the `others` cover, each counted by itself.
    private static func coverage(of window: Rect, by others: [Rect]) -> Double {
        others.reduce(0) { $0 + window.overlap(with: $1) }
    }
}

// Edges and measures of a rectangle in a space with y up or down: `minY`
// is its smaller y, whichever edge that is.
extension Rect {
    fileprivate var minX: Double { origin.x }
    fileprivate var maxX: Double { origin.x + size.width }
    fileprivate var minY: Double { origin.y }
    fileprivate var maxY: Double { origin.y + size.height }
    fileprivate var area: Double { size.width * size.height }

    fileprivate var centre: Point {
        Point(x: origin.x + size.width / 2, y: origin.y + size.height / 2)
    }

    // Whether `point` is inside: left and lower edges in, the others out,
    // so a point on a shared edge belongs to one screen.
    fileprivate func contains(_ point: Point) -> Bool {
        point.x >= minX && point.x < maxX && point.y >= minY && point.y < maxY
    }

    // Whether all of `other` is inside.
    fileprivate func holds(_ other: Rect) -> Bool {
        other.minX >= minX && other.maxX <= maxX && other.minY >= minY && other.maxY <= maxY
    }

    // The square of how far apart this rectangle's and `other`'s origins
    // are, which orders places by distance.
    fileprivate func distance(to other: Rect) -> Double {
        let across = minX - other.minX
        let up = minY - other.minY
        return across * across + up * up
    }

    // The area this rectangle and `other` share; 0 when they don't meet.
    fileprivate func overlap(with other: Rect) -> Double {
        let width = min(maxX, other.maxX) - max(minX, other.minX)
        let height = min(maxY, other.maxY) - max(minY, other.minY)
        return max(width, 0) * max(height, 0)
    }
}
