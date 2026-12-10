import SashwireCore

@testable import SashwireAppCore

// The share input is mapped into, and the events the input tests send and
// expect. The share is an 800 × 400 point crop at (100, 100) of the
// display left of the main one, captured at 2× into 1600 × 800 frames.
extension AppCoreFixtures {
    static let inputConfig = CaptureConfig(
        displayID: 2, sourceRect: rect(100, 100, 800, 400),
        outputSize: PixelSize(width: 1600, height: 800))

    static let inputGeometry = ShareGeometry(display: left.frame, config: inputConfig)

    // A frame pixel in the middle of the share, and the global point
    // `inputGeometry` maps it to.
    static let framePixel = Point(x: 400, y: 200)
    static let screenPoint = Point(x: -1620, y: 20)

    // A key going down in window 42.
    static func keyDown(_ keyCode: UInt16?, _ text: String, _ modifiers: Modifiers = [])
        -> InputEvent
    {
        .key(
            KeyEvent(windowID: 42, keyCode: keyCode, text: text, modifiers: modifiers, phase: .down)
        )
    }

    // A key going up in window 42; ups type nothing.
    static func keyUp(_ keyCode: UInt16?, _ modifiers: Modifiers = []) -> InputEvent {
        .key(KeyEvent(windowID: 42, keyCode: keyCode, text: "", modifiers: modifiers, phase: .up))
    }

    // A mouse event in window 42, at `framePixel` unless given.
    static func mouse(
        _ action: MouseAction,
        _ button: MouseButton,
        at pixel: Point = framePixel,
        scrollY: Int16 = 0,
        modifiers: Modifiers = [],
        isPastEdge: Bool = false
    ) -> InputEvent {
        .mouse(
            MouseEvent(
                windowID: 42, x: pixel.x, y: pixel.y, button: button, action: action, scrollX: 0,
                scrollY: scrollY, modifiers: modifiers, isPastEdge: isPastEdge))
    }

    // A planned key event.
    static func postedKey(
        _ stroke: KeyStroke, _ keyCode: UInt16, _ text: String = "", _ flags: Modifiers = []
    ) -> PostedInput {
        .key(PostedKey(keyCode: keyCode, text: text, flags: flags, stroke: stroke))
    }

    // A planned button event, at `screenPoint` unless given.
    static func postedMouse(
        _ action: PostedMouseAction,
        _ button: MouseButton,
        at point: Point = screenPoint,
        clickCount: Int,
        flags: Modifiers = []
    ) -> PostedInput {
        .mouse(
            PostedMouse(
                action: action, button: button, point: point, flags: flags, clickCount: clickCount))
    }

    // A planned move: no button, no clicks.
    static func postedMove(to point: Point = screenPoint, flags: Modifiers = []) -> PostedInput {
        .mouse(
            PostedMouse(action: .move, button: .noButton, point: point, flags: flags, clickCount: 0)
        )
    }
}
