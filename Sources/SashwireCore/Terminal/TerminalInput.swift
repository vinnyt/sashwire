// What `TerminalInputParser` makes of the bytes a terminal sends: keys,
// mouse reports, focus changes, pastes and the replies the CLI asks for.

/// Something the terminal sent.
public enum TerminalInput: Equatable, Sendable {
    /// A key pressed, repeated or released.
    case key(KeyPress)

    /// A mouse button, motion or wheel report.
    case mouse(MouseReport)

    /// The terminal gained or lost focus.
    case focus(FocusChange)

    /// Part of a bracketed paste.
    case paste(PasteEvent)

    /// A Kitty graphics reply, `ESC _ G i=<id> ; <message> ESC \`. The
    /// message keeps only printable ASCII.
    case graphicsReply(imageID: UInt32, message: String)

    /// A primary device attributes (DA1) reply, `CSI ? … c`.
    case deviceAttributes

    /// A status report saying the terminal works, `CSI 0 n`: the answer
    /// to `TerminalControl.statusQuery`.
    case statusReport

    /// A cell size reply, `CSI 6 ; height ; width t`, in pixels.
    case cellSize(width: Int, height: Int)

    /// The Kitty keyboard flags in force, `CSI ? flags u`.
    case keyboardFlags(Int)

    /// A private mode's setting (DECRPM), `CSI ? mode ; setting $ y`.
    case modeReport(mode: Int, setting: ModeSetting)
}

/// A key event, as the terminal reported it.
public struct KeyPress: Equatable, Sendable {
    /// The key.
    public let key: TerminalKey

    /// The modifiers the terminal reported as held.
    public let modifiers: KeyModifiers

    /// Whether the key went down, repeated or went up.
    public let action: KeyAction

    /// The text the key types, which may be empty.
    public let text: String

    /// A key event for `key`.
    public init(key: TerminalKey, modifiers: KeyModifiers, action: KeyAction, text: String) {
        self.key = key
        self.modifiers = modifiers
        self.action = action
        self.text = text
    }
}

/// Which key a `KeyPress` is about.
public enum TerminalKey: Equatable, Sendable {
    /// A key named by the character the terminal reported for it.
    case character(Unicode.Scalar)

    /// A key with a name rather than a character.
    case named(NamedKey)

    /// A function key, F1 to F35.
    case function(Int)

    /// A modifier key alone. The value has one bit.
    case modifier(KeyModifiers)

    /// A Kitty key code Sashwire doesn't use, such as Caps Lock's.
    case unmapped(UInt32)
}

/// Keys with a name rather than a character.
public enum NamedKey: Equatable, Sendable {
    /// Esc.
    case escape

    /// Return.
    case enter

    /// Tab.
    case tab

    /// Backspace (the Mac's Delete key).
    case backspace

    /// Insert.
    case insert

    /// Forward delete.
    case delete

    /// Left arrow.
    case left

    /// Right arrow.
    case right

    /// Up arrow.
    case up

    /// Down arrow.
    case down

    /// Page Up.
    case pageUp

    /// Page Down.
    case pageDown

    /// Home.
    case home

    /// End.
    case end
}

/// Modifiers held with a key or mouse report, in the Kitty keyboard
/// protocol's bits.
public struct KeyModifiers: OptionSet, Equatable, Sendable {
    /// The modifier bits.
    public let rawValue: UInt8

    /// Modifiers from their bits.
    public init(rawValue: UInt8) {
        self.rawValue = rawValue
    }

    /// Shift.
    public static let shift = KeyModifiers(rawValue: 1 << 0)

    /// Alt (Option on a Mac).
    public static let alt = KeyModifiers(rawValue: 1 << 1)

    /// Control.
    public static let control = KeyModifiers(rawValue: 1 << 2)

    /// Super (Command on a Mac).
    public static let superKey = KeyModifiers(rawValue: 1 << 3)

    /// Hyper.
    public static let hyper = KeyModifiers(rawValue: 1 << 4)

    /// Meta.
    public static let meta = KeyModifiers(rawValue: 1 << 5)

    /// Caps Lock is on.
    public static let capsLock = KeyModifiers(rawValue: 1 << 6)

    /// Num Lock is on.
    public static let numLock = KeyModifiers(rawValue: 1 << 7)

    /// Caps Lock and Num Lock: states of the keyboard, not keys held.
    /// Kitty keys report them with every event, so checks for a key with
    /// given modifiers leave them out.
    public static let locks: KeyModifiers = [.capsLock, .numLock]
}

/// What a key did.
public enum KeyAction: Equatable, Sendable {
    /// The key went down.
    case press

    /// The key is held and repeated.
    case repeated

    /// The key went up.
    case release

    /// The key went down and up, from an encoding that never reports a
    /// release.
    case tap
}

/// A mouse report (SGR), with the position as the terminal reported it.
public struct MouseReport: Equatable, Sendable {
    /// What the mouse did.
    public let action: MouseReportAction

    /// Horizontal position as reported, in cells or pixels; never negative.
    public let x: Int

    /// Vertical position as reported, in cells or pixels; never negative.
    public let y: Int

    /// Shift, alt and control: the only modifiers a report carries.
    public let modifiers: KeyModifiers
}

/// What the mouse did in a `MouseReport`.
public enum MouseReportAction: Equatable, Sendable {
    /// A button went down.
    case press(PointerButton)

    /// A button went up.
    case release(PointerButton)

    /// The pointer moved, with this button held, or none.
    case motion(PointerButton?)

    /// The wheel turned one step.
    case wheel(WheelDirection)
}

/// A mouse button.
public enum PointerButton: Equatable, Sendable {
    /// The left (primary) button.
    case left

    /// The middle button.
    case middle

    /// The right (secondary) button.
    case right
}

/// Which way the wheel turned.
public enum WheelDirection: Equatable, Sendable {
    /// Away from the person.
    case up

    /// Towards the person.
    case down

    /// Sideways, left.
    case left

    /// Sideways, right.
    case right
}

/// The terminal gaining or losing focus.
public enum FocusChange: Equatable, Sendable {
    /// The terminal gained focus.
    case gained

    /// The terminal lost focus.
    case lost
}

/// Part of a bracketed paste.
public enum PasteEvent: Equatable, Sendable {
    /// The paste began.
    case started

    /// Pasted text, never decoded as keys.
    case text(String)

    /// The paste ended.
    case ended
}

/// A mode's setting in a DECRPM reply.
public enum ModeSetting: Int, Equatable, Sendable {
    /// The terminal doesn't know the mode.
    case notRecognized = 0

    /// The mode is on.
    case set

    /// The mode is off.
    case reset

    /// The mode is on and can't be turned off.
    case permanentlySet

    /// The mode is off and can't be turned on.
    case permanentlyReset
}
