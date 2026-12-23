import SashwireCore

/// Sashwire's row in System Settings' list of apps, as Accessibility
/// reports it. Frames are in window-list space (points, top-left origin,
/// y down).
public struct SettingsRow: Equatable, Sendable {
    /// Whether Sashwire's switch is on.
    public enum Switch: Equatable, Sendable {
        case turnedOn
        case turnedOff
    }

    /// The row's frame.
    public let frame: Rect

    /// The part of the page that shows; a row outside it is scrolled away.
    public let page: Rect

    /// Its switch.
    public let state: Switch

    /// The window server's number of System Settings' window.
    public let windowID: UInt32

    /// A row as read.
    public init(frame: Rect, page: Rect, state: Switch, windowID: UInt32) {
        self.frame = frame
        self.page = page
        self.state = state
        self.windowID = windowID
    }

    /// The scroll bar's value, from 0 to 1, that puts the row in the middle
    /// of the page, or as near as the page scrolls: `value` is the bar's
    /// now, and the page scrolls over `contentHeight` points.
    public func centred(from value: Double, contentHeight: Double) -> Double {
        let scrolled = contentHeight - page.size.height
        guard scrolled > 0 else {
            return value
        }

        let distance = Self.middle(of: frame) - Self.middle(of: page)
        return min(max(value + distance / scrolled, 0), 1)
    }

    // Whether all of the row's height shows.
    var isInView: Bool {
        let bottom = frame.origin.y + frame.size.height
        return frame.origin.y >= page.origin.y && bottom <= page.origin.y + page.size.height
    }

    private static func middle(of rect: Rect) -> Double {
        rect.origin.y + rect.size.height / 2
    }
}

/// Finds Sashwire's row in System Settings. It needs the permission to
/// control apps.
public protocol SettingsRowReading: Sendable {
    /// The row now; nil when the page open there has none, or can't be
    /// read.
    func row() async -> SettingsRow?

    /// Scrolls the page to the row, if it has one.
    func scrollToRow() async
}

/// The ring around Sashwire's row: it lies on System Settings' window,
/// under every window above that, and takes no clicks.
@MainActor
public protocol RowRingShowing {
    /// Shows the ring around `frame`, in AppKit space (bottom-left origin,
    /// y up), just above the window numbered `windowID`. Called while
    /// shown, it moves the ring.
    func show(around frame: Rect, above windowID: UInt32)

    /// Takes the ring away, if it shows.
    func hide()
}

/// What points at Sashwire's row.
public struct RowPointing {
    /// Finds the row.
    public let rows: any SettingsRowReading

    /// The ring around it.
    public let ring: any RowRingShowing

    /// How the ring waits between two looks at the row.
    public let sleeper: any PollSleeper

    /// What setup points with.
    public init(
        rows: any SettingsRowReading, ring: any RowRingShowing, sleeper: any PollSleeper
    ) {
        self.rows = rows
        self.ring = ring
        self.sleeper = sleeper
    }
}
