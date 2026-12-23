import AppKit
import SashwireAppCore

// Moves the setup window, and what its page shows, on one clock: each time
// the display is about to refresh, it sets the window's frame and the
// page's parts together. With two clocks, the cards would slip against the
// window's edge.
//
// The window's top-left corner and its height move apart from each other,
// so the window can make way while its page still changes.
@MainActor
final class SetupGlide: NSObject {
    // One value's way from `start` to `end` in `duration` seconds.
    private struct Track {
        let start: CGFloat
        let end: CGFloat
        let duration: TimeInterval

        // When it set off, on the display's clock; nil until its first
        // refresh.
        var began: CFTimeInterval?

        // It sets off at `time`, unless it did before.
        mutating func setOff(at time: CFTimeInterval) {
            began = began ?? time
        }

        // Seconds since it set off.
        func elapsed(at now: CFTimeInterval) -> TimeInterval {
            began.map { now - $0 } ?? 0
        }

        func value(at now: CFTimeInterval) -> CGFloat {
            start + (end - start)
                * SetupMotion.progress(after: elapsed(at: now), of: duration)
        }

        func isOver(at now: CFTimeInterval) -> Bool {
            elapsed(at: now) >= duration
        }
    }

    // A page change under way: the parts to show, and what follows.
    private struct Change {
        let transition: SetupTransition
        let completion: @MainActor () -> Void
    }

    // How long the window takes to make way, in seconds.
    private static let makingWay: TimeInterval = 0.35

    private let window: NSWindow
    private var link: CADisplayLink?
    private var left: Track?
    private var top: Track?
    private var height: Track?
    private var change: Change?

    init(window: NSWindow) {
        self.window = window
    }

    // The window's frame once it is still.
    var destination: NSRect {
        let frame = window.frame
        return Self.frame(
            left: left?.end ?? frame.minX, top: top?.end ?? frame.maxY,
            height: height?.end ?? frame.height, width: frame.width)
    }

    // Moves the window to `corner`, its bottom-left one once it is still.
    func move(to corner: NSPoint) {
        moveTop(to: corner.y + destination.height, over: Self.makingWay)
        moveLeft(to: corner.x, over: Self.makingWay)
        run()
    }

    // Takes the window to `frame` as `transition` changes its page, then
    // calls `completion`; not if `finish()` or another change ends it first.
    func change(
        to frame: NSRect, showing transition: SetupTransition,
        completion: @escaping @MainActor () -> Void
    ) {
        // The corner stays, or goes on to where it was going, unless the
        // new height doesn't fit the screen there.
        if frame.maxY != destination.maxY {
            moveTop(to: frame.maxY, over: SetupMotion.duration)
        }

        height = Track(
            start: window.frame.height, end: frame.height, duration: SetupMotion.duration)
        change = Change(transition: transition, completion: completion)
        run()
    }

    // Puts the window where it was going and ends the page change.
    func finish() {
        guard link != nil else {
            return
        }

        window.setFrame(destination, display: true)
        stop()
        change = nil
    }

    private func moveTop(to end: CGFloat, over duration: TimeInterval) {
        top = Track(start: window.frame.maxY, end: end, duration: duration)
    }

    private func moveLeft(to end: CGFloat, over duration: TimeInterval) {
        left = Track(start: window.frame.minX, end: end, duration: duration)
    }

    private func run() {
        guard link == nil else {
            return
        }

        link = window.displayLink(target: self, selector: #selector(refresh(_:)))
        link?.add(to: .main, forMode: .common)
    }

    private func stop() {
        link?.invalidate()
        link = nil
        left = nil
        top = nil
        height = nil
    }

    // The display refreshes at `targetTimestamp`: shows everything as it is
    // then.
    @objc private func refresh(_ link: CADisplayLink) {
        left?.setOff(at: link.timestamp)
        top?.setOff(at: link.timestamp)
        height?.setOff(at: link.timestamp)

        let now = link.targetTimestamp
        let frame = window.frame
        let next = Self.frame(
            left: left?.value(at: now) ?? frame.minX, top: top?.value(at: now) ?? frame.maxY,
            height: height?.value(at: now) ?? frame.height, width: frame.width)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        window.setFrame(
            window.backingAlignedRect(next, options: .alignAllEdgesNearest), display: true)
        if let height {
            change?.transition.show(after: height.elapsed(at: now))
        }
        CATransaction.commit()

        guard [left, top, height].allSatisfy({ $0?.isOver(at: now) ?? true }) else {
            return
        }

        let ended = change
        finish()
        ended?.completion()
    }

    // The frame with this top-left corner and size, in AppKit space (y up).
    private static func frame(left: CGFloat, top: CGFloat, height: CGFloat, width: CGFloat)
        -> NSRect
    {
        NSRect(x: left, y: top - height, width: width, height: height)
    }
}
