import SashwireCore

// What SashwireMac posts as CGEvents. `InputState` plans these from wire
// events; the adapter only translates them.

/// An event to post on the Mac.
public enum PostedInput: Equatable, Sendable {
    /// A key going down, repeating or going up.
    case key(PostedKey)

    /// A pointer move, or a button going down, up or dragged.
    case mouse(PostedMouse)

    /// A scroll-wheel turn.
    case scroll(PostedScroll)
}

/// A key event to post.
public struct PostedKey: Equatable, Sendable {
    /// The virtual key code.
    public let keyCode: UInt16

    /// The text the key types, at most 20 UTF-16 units and free of control
    /// characters; empty on an up.
    public let text: String

    /// Modifier keys held.
    public let flags: Modifiers

    /// Down, autorepeat or up.
    public let stroke: KeyStroke

    /// A `stroke` of key `keyCode` typing `text` with `flags` held.
    public init(keyCode: UInt16, text: String, flags: Modifiers, stroke: KeyStroke) {
        self.keyCode = keyCode
        self.text = text
        self.flags = flags
        self.stroke = stroke
    }
}

/// What a posted key does.
public enum KeyStroke: Equatable, Sendable {
    /// The key goes down.
    case down

    /// The held key repeats.
    case autorepeat

    /// The key goes up.
    case up
}

/// A pointer or button event to post.
public struct PostedMouse: Equatable, Sendable {
    /// What the pointer or button does.
    public let action: PostedMouseAction

    /// The button; `.noButton` for a move.
    public let button: MouseButton

    /// Where, in global display points.
    public let point: Point

    /// Modifier keys held.
    public let flags: Modifiers

    /// Which click of a run this press belongs to (1 to 3), carried by its
    /// drags and release; 0 for a move.
    public let clickCount: Int

    /// `action` of `button` at `point` with `flags` held.
    public init(
        action: PostedMouseAction,
        button: MouseButton,
        point: Point,
        flags: Modifiers,
        clickCount: Int
    ) {
        self.action = action
        self.button = button
        self.point = point
        self.flags = flags
        self.clickCount = clickCount
    }
}

/// What a posted pointer event does.
public enum PostedMouseAction: Equatable, Sendable {
    /// The pointer moves with no button held.
    case move

    /// A button goes down.
    case down

    /// A button goes up.
    case up

    /// The pointer moves with a button held.
    case drag
}

/// A scroll-wheel event to post, in lines.
public struct PostedScroll: Equatable, Sendable {
    /// Where, in global display points.
    public let point: Point

    /// Lines across: positive scrolls left (CGEvent's second wheel).
    public let deltaX: Int32

    /// Lines down the page: positive scrolls up (CGEvent's first wheel).
    public let deltaY: Int32

    /// Modifier keys held.
    public let flags: Modifiers

    /// A scroll of `deltaX` and `deltaY` lines at `point` with `flags` held.
    public init(point: Point, deltaX: Int32, deltaY: Int32, flags: Modifiers) {
        self.point = point
        self.deltaX = deltaX
        self.deltaY = deltaY
        self.flags = flags
    }
}
