import CoreGraphics
import SashwireAppCore
import SashwireCore

/// Posts planned input as CGEvents: from a HID system state source to the
/// HID event tap, or to one app, its pointer events addressed to a window
/// (`WindowEvent`). Logs nothing: input never reaches a log.
public struct CGEventPoster: InputPosting {
    // Each modifier and the CGEvent flag that carries it.
    private static let flagMasks: [(modifier: Modifiers, mask: CGEventFlags)] = [
        (.shift, .maskShift),
        (.control, .maskControl),
        (.option, .maskAlternate),
        (.command, .maskCommand),
    ]

    // `keyboardEventAutorepeat`'s value for a repeat.
    private static let autorepeatValue: Int64 = 1

    // Scroll events carry the vertical and the horizontal wheel.
    private static let wheelCount: UInt32 = 2

    /// A poster of events.
    public init() {}

    /// Posts `inputs` in order. An event CGEvent can't create is skipped.
    public func post(_ inputs: [PostedInput], by route: InputRoute) {
        guard let source = CGEventSource(stateID: .hidSystemState) else {
            return
        }

        for input in inputs {
            switch route {
            case .stream:
                Self.event(for: input, source: source)?.post(tap: .cghidEventTap)
            case .app(let pid, let window):
                Self.event(for: input, in: window, source: source)?.postToPid(pid)
            }
        }
    }

    // `input`'s event for the app that owns `window`; nil for a pointer
    // event with no window, which no app would take.
    private static func event(
        for input: PostedInput, in window: ScreenWindow?, source: CGEventSource
    ) -> CGEvent? {
        guard let event = event(for: input, source: source) else {
            return nil
        }

        switch input {
        case .key:
            return event
        case .mouse(let mouse):
            return window.flatMap { WindowEvent.event(event, at: mouse.point, in: $0) }
        case .scroll(let scroll):
            return window.flatMap { WindowEvent.event(event, at: scroll.point, in: $0) }
        }
    }

    private static func event(for input: PostedInput, source: CGEventSource) -> CGEvent? {
        switch input {
        case .key(let key):
            keyEvent(key, source: source)
        case .mouse(let mouse):
            mouseEvent(mouse, source: source)
        case .scroll(let scroll):
            scrollEvent(scroll, source: source)
        }
    }

    // Flags are set to exactly the key's own, never the source's: the
    // blocked-shortcut check saw only these. The text array's pointer
    // lives only for the call (the spec's pointer exception).
    private static func keyEvent(_ key: PostedKey, source: CGEventSource) -> CGEvent? {
        let event = CGEvent(
            keyboardEventSource: source, virtualKey: CGKeyCode(key.keyCode),
            keyDown: key.stroke != .up)
        guard let event else {
            return nil
        }

        event.flags = flags(for: key.flags)
        if key.stroke == .autorepeat {
            event.setIntegerValueField(.keyboardEventAutorepeat, value: autorepeatValue)
        }
        if !key.text.isEmpty {
            let units = Array(key.text.utf16)
            event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
        }
        return event
    }

    private static func mouseEvent(_ mouse: PostedMouse, source: CGEventSource) -> CGEvent? {
        guard let kind = MouseKind(mouse) else {
            return nil
        }

        let event = CGEvent(
            mouseEventSource: source, mouseType: kind.type,
            mouseCursorPosition: CGPoint(x: mouse.point.x, y: mouse.point.y),
            mouseButton: kind.button)
        guard let event else {
            return nil
        }

        event.flags = flags(for: mouse.flags)
        event.setIntegerValueField(.mouseEventClickState, value: Int64(mouse.clickCount))
        return event
    }

    private static func scrollEvent(_ scroll: PostedScroll, source: CGEventSource) -> CGEvent? {
        let event = CGEvent(
            scrollWheelEvent2Source: source, units: .line, wheelCount: wheelCount,
            wheel1: scroll.deltaY, wheel2: scroll.deltaX, wheel3: 0)
        guard let event else {
            return nil
        }

        event.location = CGPoint(x: scroll.point.x, y: scroll.point.y)
        event.flags = flags(for: scroll.flags)
        return event
    }

    // Exactly the flags for `modifiers`, nothing else.
    private static func flags(for modifiers: Modifiers) -> CGEventFlags {
        flagMasks.reduce(into: CGEventFlags()) { flags, pair in
            if modifiers.contains(pair.modifier) {
                flags.insert(pair.mask)
            }
        }
    }
}

// A pointer event's CGEvent type and button.
private struct MouseKind {
    let type: CGEventType
    let button: CGMouseButton

    // `mouse`'s type and button; nil for a press, release or drag of no
    // button. A move's button is ignored by CGEvent.
    init?(_ mouse: PostedMouse) {
        switch (mouse.action, ButtonTypes(mouse.button)) {
        case (.move, _):
            self.init(type: .mouseMoved, button: .left)
        case (_, nil):
            return nil
        case (.down, let types?):
            self.init(type: types.down, button: types.button)
        case (.up, let types?):
            self.init(type: types.up, button: types.button)
        case (.drag, let types?):
            self.init(type: types.dragged, button: types.button)
        }
    }

    init(type: CGEventType, button: CGMouseButton) {
        self.type = type
        self.button = button
    }
}

// One button's CGEvent types: the middle button is CGEvent's "other"
// button `.center`.
private struct ButtonTypes {
    let down: CGEventType
    let up: CGEventType
    let dragged: CGEventType
    let button: CGMouseButton

    // `button`'s types; nil for no button.
    init?(_ button: MouseButton) {
        switch button {
        case .left:
            self.init(
                down: .leftMouseDown, up: .leftMouseUp, dragged: .leftMouseDragged, button: .left)
        case .right:
            self.init(
                down: .rightMouseDown, up: .rightMouseUp, dragged: .rightMouseDragged,
                button: .right)
        case .middle:
            self.init(
                down: .otherMouseDown, up: .otherMouseUp, dragged: .otherMouseDragged,
                button: .center)
        case .noButton:
            return nil
        }
    }

    init(down: CGEventType, up: CGEventType, dragged: CGEventType, button: CGMouseButton) {
        self.down = down
        self.up = up
        self.dragged = dragged
        self.button = button
    }
}
