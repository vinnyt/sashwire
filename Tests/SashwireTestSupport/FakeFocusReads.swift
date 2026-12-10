import SashwireAppCore
import SashwireCore
import Synchronization

/// One read a `FakeFocusReads` or `FakeAXWindow` answered.
public enum FocusRead: Equatable, Sendable {
    /// The frontmost app.
    case frontmost

    /// The shared window, from the window server.
    case shared

    /// The app's focused window.
    case focusedWindow

    /// A window's frame, title and number.
    case summary

    /// A window's role.
    case role

    /// A window's identifier.
    case identifier

    /// A window's parent.
    case parent

    /// The app's on-screen windows.
    case appWindows

    /// The displays.
    case displays
}

/// The reads one focus decision made, in order.
public final class FocusReadLog: Sendable {
    private let reads = Mutex<[FocusRead]>([])

    /// An empty log.
    public init() {}

    /// The reads made, in order.
    public var recorded: [FocusRead] {
        reads.withLock { $0 }
    }

    /// Records `read`.
    public func record(_ read: FocusRead) {
        reads.withLock { $0.append(read) }
    }
}

/// A window as Accessibility would report it, recording each attribute
/// read in `log`.
public final class FakeAXWindow: AXWindowNode, Sendable {
    private let ownSummary: WindowSummary?
    private let ownRole: String?
    private let ownIdentifier: String?
    private let ownParent: FakeAXWindow?
    private let log: FocusReadLog

    /// A window reporting `summary` (nil: unreadable), `role`,
    /// `identifier` and `parent`, recording its reads in `log`.
    public init(
        summary: WindowSummary?, role: String?, identifier: String? = nil,
        parent: FakeAXWindow? = nil, log: FocusReadLog = FocusReadLog()
    ) {
        ownSummary = summary
        ownRole = role
        ownIdentifier = identifier
        ownParent = parent
        self.log = log
    }

    /// Its scripted summary.
    public func summary() -> WindowSummary? {
        log.record(.summary)
        return ownSummary
    }

    /// Its scripted role.
    public func role() -> String? {
        log.record(.role)
        return ownRole
    }

    /// Its scripted identifier.
    public func identifier() -> String? {
        log.record(.identifier)
        return ownIdentifier
    }

    /// Its scripted parent.
    public func parent() -> FakeAXWindow? {
        log.record(.parent)
        return ownParent
    }
}

/// The reads of one focus decision, answered from a script and recorded
/// in `log`.
public struct FakeFocusReads: FocusReads {
    /// Where the reads are recorded; give the windows the same log.
    public let log: FocusReadLog

    private let frontmostApp: AXRead<Int32>
    private let sharedWindow: TargetWindow
    private let focused: AXRead<FakeAXWindow>
    private let listed: [ScreenWindow]
    private let displayFrames: [Rect]

    /// Reads answering `frontmost`, `shared`, `focused`, `appWindows` and
    /// `displays`, recorded in `log`.
    public init(
        frontmost: AXRead<Int32>, shared: TargetWindow, focused: AXRead<FakeAXWindow>,
        appWindows: [ScreenWindow], displays: [Rect], log: FocusReadLog
    ) {
        frontmostApp = frontmost
        sharedWindow = shared
        self.focused = focused
        listed = appWindows
        displayFrames = displays
        self.log = log
    }

    /// The scripted frontmost app.
    public func frontmost() -> AXRead<Int32> {
        log.record(.frontmost)
        return frontmostApp
    }

    /// The scripted shared window.
    public func shared() -> TargetWindow {
        log.record(.shared)
        return sharedWindow
    }

    /// The scripted focused window.
    public func focusedWindow() -> AXRead<FakeAXWindow> {
        log.record(.focusedWindow)
        return focused
    }

    /// The scripted on-screen windows.
    public func appWindows() -> [ScreenWindow] {
        log.record(.appWindows)
        return listed
    }

    /// The scripted displays.
    public func displays() -> [Rect] {
        log.record(.displays)
        return displayFrames
    }
}
