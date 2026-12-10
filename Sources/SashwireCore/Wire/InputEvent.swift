import Foundation

// Payloads of `input` messages. See ControlPayloads.swift for the rest.

/// A key or mouse event for a shown window.
public enum InputEvent: Codable, Equatable, Sendable {
    /// A key press or release.
    case key(KeyEvent)

    /// A mouse move, click, drag or scroll.
    case mouse(MouseEvent)

    func validate() throws(WireError) {
        switch self {
        case .key(let event):
            try event.validate()
        case .mouse(let event):
            try event.validate()
        }
    }
}

/// A key press or release.
public struct KeyEvent: Codable, Equatable, Sendable {
    /// The window the key is for.
    public let windowID: UInt32

    /// The macOS virtual key code, when the key has one.
    public let keyCode: UInt16?

    /// The text the key types, which may be empty.
    public let text: String

    /// Modifier keys held during the event.
    public let modifiers: Modifiers

    /// Whether the key went down or up.
    public let phase: KeyPhase

    /// A key event for window `windowID`.
    public init(
        windowID: UInt32,
        keyCode: UInt16?,
        text: String,
        modifiers: Modifiers,
        phase: KeyPhase
    ) {
        self.windowID = windowID
        self.keyCode = keyCode
        self.text = text
        self.modifiers = modifiers
        self.phase = phase
    }

    func validate() throws(WireError) {
        try WireLimits.checkLength(text, .input)
    }
}

/// Modifier keys held during a key or mouse event.
public struct Modifiers: OptionSet, Codable, Equatable, Sendable {
    /// The modifier bits. Raw values are part of the protocol.
    public let rawValue: UInt8

    /// Modifiers from their bits.
    public init(rawValue: UInt8) {
        self.rawValue = rawValue
    }

    /// Shift.
    public static let shift = Modifiers(rawValue: 1 << 0)

    /// Control.
    public static let control = Modifiers(rawValue: 1 << 1)

    /// Option.
    public static let option = Modifiers(rawValue: 1 << 2)

    /// Command.
    public static let command = Modifiers(rawValue: 1 << 3)
}

/// Whether a key went down or up.
public enum KeyPhase: String, Codable, Equatable, Sendable {
    /// The key was pressed.
    case down

    /// The key was released.
    case up
}

/// A mouse move, click, drag or scroll.
public struct MouseEvent: Codable, Equatable, Sendable {
    /// The window the event is for.
    public let windowID: UInt32

    /// Horizontal position in the shared window's frame, in pixels from its
    /// left edge.
    public let x: Double

    /// Vertical position in the shared window's frame, in pixels from its
    /// top edge.
    public let y: Double

    /// The button involved, if any.
    public let button: MouseButton

    /// What the mouse did.
    public let action: MouseAction

    /// Horizontal scroll amount, for `.scroll`: positive scrolls left, as
    /// CGEvent's second wheel.
    public let scrollX: Int16

    /// Vertical scroll amount, for `.scroll`: positive scrolls up, as
    /// CGEvent's first wheel.
    public let scrollY: Int16

    /// Modifier keys held during the event.
    public let modifiers: Modifiers

    /// Whether the pointer was past the picture's edge, for a drag or
    /// release: (`x`, `y`) is then clamped to the edge, and nothing may
    /// take the point.
    public var isPastEdge: Bool {
        edge == .past
    }

    // Where the pointer was beside the picture, as sent: `"edge":"past"`,
    // or no key, so an unmarked event is sent as before. A peer that
    // predates the key ignores it, and an event from one decodes
    // unmarked, so the protocol keeps its version.
    private enum Edge: String, Codable {
        case past
    }

    private let edge: Edge?

    /// A mouse event for window `windowID` at (`x`, `y`) in the window's
    /// frame pixels, origin top-left; `isPastEdge` when the pointer was
    /// past the picture's edge.
    public init(
        windowID: UInt32,
        x: Double,
        y: Double,
        button: MouseButton,
        action: MouseAction,
        scrollX: Int16,
        scrollY: Int16,
        modifiers: Modifiers,
        isPastEdge: Bool = false
    ) {
        self.windowID = windowID
        self.x = x
        self.y = y
        self.button = button
        self.action = action
        self.scrollX = scrollX
        self.scrollY = scrollY
        self.modifiers = modifiers
        self.edge = isPastEdge ? .past : nil
    }

    func validate() throws(WireError) {
        guard x.isFinite, y.isFinite else {
            throw .malformed(.input)
        }
    }
}

/// The mouse button in a mouse event.
public enum MouseButton: String, Codable, Equatable, Sendable {
    /// No button, as in a plain move or a scroll.
    case noButton

    /// The left (primary) button.
    case left

    /// The right (secondary) button.
    case right

    /// The middle button.
    case middle
}

/// What the mouse did.
public enum MouseAction: String, Codable, Equatable, Sendable {
    /// Moved with no button held.
    case move

    /// A button went down.
    case down

    /// A button went up.
    case up

    /// Moved with a button held.
    case drag

    /// Scrolled by `scrollX` and `scrollY`.
    case scroll
}
