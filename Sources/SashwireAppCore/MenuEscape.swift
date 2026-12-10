import SashwireCore

/// Where a button pressed on a menu goes up when its release can't be
/// trusted (left unmoved, past the picture's edge, or released by the
/// injector): beside the menu, where none lies, so nothing is picked, as
/// on a Mac when a press on a menu's item is dragged off it and released
/// outside. The press point would pick the item pressed.
///
/// The points tried, in order: where the pointer last went, then beside
/// each edge of the pressed menu, level with the pointer, and beside each
/// corner, `margin` outside it, nearest the pointer first. The window
/// server's hit test, asking no app, decides: the first point on a window
/// of the app that isn't a menu (`ScreenWindow.isMenu(of:)`) is taken;
/// else the first on none of its menus (nothing, or another app's
/// window: the up still goes to the app that took the down); else none.
enum MenuEscape {
    /// How far outside the pressed menu the points beside it lie.
    static let margin = 1.0

    /// The points to try for a menu at `menu`, the pointer last at
    /// `pointer`.
    static func candidates(around menu: Rect, from pointer: Point) -> [Point] {
        let left = menu.origin.x - margin
        let right = menu.origin.x + menu.size.width + margin
        let top = menu.origin.y - margin
        let bottom = menu.origin.y + menu.size.height + margin
        let level = Point(
            x: min(max(pointer.x, left + margin), right - margin),
            y: min(max(pointer.y, top + margin), bottom - margin))
        let beside = [
            Point(x: left, y: level.y), Point(x: right, y: level.y),
            Point(x: level.x, y: top), Point(x: level.x, y: bottom),
            Point(x: left, y: top), Point(x: right, y: top),
            Point(x: left, y: bottom), Point(x: right, y: bottom),
        ]
        return [pointer] + beside.sorted { distance($0, pointer) < distance($1, pointer) }
    }

    /// The point to release a button pressed on `menu` at, the app's
    /// process ID `pid`, read with `focus`; nil when every point tried has
    /// one of the app's menus.
    static func point(
        around menu: Rect, from pointer: Point, pid: Int32, using focus: any WindowFocusing
    ) async -> Point? {
        var spare: Point?
        for point in candidates(around: menu, from: pointer) {
            let window = await focus.window(at: point)
            if let window, window.ownerPID == pid, !window.isMenu(of: pid) {
                return point
            }
            if spare == nil, window?.isMenu(of: pid) != true {
                spare = point
            }
        }
        return spare
    }

    // The squared distance between `one` and `other`, which orders them as
    // the distance does.
    private static func distance(_ one: Point, _ other: Point) -> Double {
        let across = one.x - other.x
        let down = one.y - other.y
        return across * across + down * down
    }
}
