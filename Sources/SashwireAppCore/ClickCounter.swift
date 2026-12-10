import SashwireCore

/// Counts clicks into double and triple clicks: a press of the same button
/// within `interval` and `slop` of the last one counts one more, up to
/// `maxCount`; any other press starts again at 1.
struct ClickCounter {
    /// Longest time from one press to the next of the same run.
    static let interval: Duration = .milliseconds(500)

    /// Farthest a press may be from the last one, in points, to count on.
    static let slop = 4.0

    /// The highest count: a triple click.
    static let maxCount = 3

    /// The last press counted.
    private struct Press {
        let button: MouseButton
        let point: Point
        let time: ContinuousClock.Instant
        let count: Int
    }

    private var last: Press?

    /// Counts a press of `button` at `point` (global points) at `now`, and
    /// returns which click of its run it is.
    mutating func count(_ button: MouseButton, at point: Point, now: ContinuousClock.Instant)
        -> Int
    {
        var count = 1
        if let last, continues(last, button: button, point: point, now: now) {
            count = min(last.count + 1, Self.maxCount)
        }
        last = Press(button: button, point: point, time: now, count: count)
        return count
    }

    /// Whether a press of `button` at `point` at `now` continues `last`'s
    /// run.
    private func continues(
        _ last: Press, button: MouseButton, point: Point, now: ContinuousClock.Instant
    ) -> Bool {
        let deltaX = point.x - last.point.x
        let deltaY = point.y - last.point.y
        let isNear = deltaX * deltaX + deltaY * deltaY <= Self.slop * Self.slop
        let isSoon = (.zero...Self.interval).contains(now - last.time)
        return button == last.button && isNear && isSoon
    }
}
