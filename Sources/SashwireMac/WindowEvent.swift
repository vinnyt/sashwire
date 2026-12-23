import AppKit
import SashwireAppCore
import SashwireCore

/// Addresses pointer events to one window of an app, for `postToPid`.
///
/// Events in the Mac's input stream get their window from the window
/// server. One sent straight to an app skips it, and the app ignores a
/// pointer event that names no window. CGEvent has no public field for
/// the window; an `NSEvent` made for a window number carries it, so each
/// event is made that way, then given the fields of the plain one.
enum WindowEvent {
    // The fields a pointer event has beside its place and window.
    private static let pointerFields: [CGEventField] = [
        .mouseEventButtonNumber, .mouseEventClickState,
    ]

    // A scroll's distances, in lines, in points and as fixed-point lines,
    // and whether it is a trackpad's.
    private static let scrollFields: [CGEventField] = [
        .scrollWheelEventIsContinuous, .scrollWheelEventDeltaAxis1, .scrollWheelEventDeltaAxis2,
        .scrollWheelEventPointDeltaAxis1, .scrollWheelEventPointDeltaAxis2,
        .scrollWheelEventFixedPtDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis2,
    ]

    /// `plain`, a pointer event or scroll, for `window` at global `point`;
    /// nil when AppKit can't make it.
    static func event(_ plain: CGEvent, at point: Point, in window: ScreenWindow) -> CGEvent? {
        let isScroll = plain.type == .scrollWheel
        // AppKit makes no scroll from parts: a move becomes one below.
        let type = isScroll ? .mouseMoved : NSEvent.EventType(rawValue: UInt(plain.type.rawValue))
        guard let type,
            let event = NSEvent.mouseEvent(
                with: type, location: place(of: point, in: window), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: Int(window.windowID), context: nil, eventNumber: 0,
                clickCount: Int(plain.getIntegerValueField(.mouseEventClickState)), pressure: 1
            )?.cgEvent
        else {
            return nil
        }

        if isScroll {
            event.type = .scrollWheel
        }
        for field in isScroll ? scrollFields : pointerFields {
            event.setIntegerValueField(field, value: plain.getIntegerValueField(field))
        }
        event.flags = plain.flags
        return event
    }

    // Where AppKit must be told `point` is. The app reads the place from
    // the window's top left corner; AppKit, not knowing another app's
    // window, turns what it is given over by the main display's height.
    private static func place(of point: Point, in window: ScreenWindow) -> NSPoint {
        let height = CGDisplayBounds(CGMainDisplayID()).height
        return NSPoint(
            x: point.x - window.frame.origin.x, y: height - (point.y - window.frame.origin.y))
    }
}
