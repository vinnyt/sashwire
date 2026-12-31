import SashwireCore

// The protocols the input injector uses to reach macOS. SashwireMac adapts
// them to CGEvent and Accessibility; tests use the fakes in
// SashwireTestSupport.

/// How posted input reaches the shared window's app.
public enum InputRoute: Equatable, Sendable {
    /// Through the Mac's input stream, as a keyboard's and mouse's does:
    /// macOS then sends it on to the window it is for. Allowed only to an
    /// app that may control every app.
    case stream

    /// Straight to the app with process ID `pid`, for when Sashwire may
    /// control only chosen apps. A pointer event is for `window`; a key,
    /// which has none, goes to the window with the app's focus. The
    /// pointer on the Mac's screen stays where it is.
    case app(pid: Int32, window: ScreenWindow?)
}

/// Posts planned input on the Mac.
public protocol InputPosting: Sendable {
    /// Posts `inputs` in order, by `route`. Synchronous, so two posts
    /// never interleave.
    func post(_ inputs: [PostedInput], by route: InputRoute)
}

/// The window input goes to: its app's process and its window ID.
public struct FocusTarget: Equatable, Sendable {
    /// The process ID of the window's app.
    public let pid: Int32

    /// The window's ID.
    public let windowID: UInt32

    /// Window `windowID` of the app with process ID `pid`.
    public init(pid: Int32, windowID: UInt32) {
        self.pid = pid
        self.windowID = windowID
    }
}

/// Checks and raises the shared window through Accessibility, and reads
/// the panel or sheet shown with it and what lies under a press. Blocking
/// calls belong on a queue of their own, never on Swift's cooperative
/// pool, and the capture tracker's `panel(of:)` on another than a press's
/// calls, so a slow read for the picture never holds up a press. Each
/// Accessibility message waits at most the adapter's `messagingTimeout`,
/// however the app answers; a press's whole focus wait is bounded by the
/// injector's deadline (`InputInjector.focusBudget`).
public protocol WindowFocusing: Sendable {
    /// Whether `target`, or the panel or sheet shown with it, is its app's
    /// focused window and the app is frontmost, with the panel or sheet
    /// (`PanelMatching.focus(targetPID:reads:)`).
    func state(of target: FocusTarget) async -> FocusReport

    /// The window a press at `point`, in global points, would land on, by
    /// the window server's own hit test: it passes through windows that let
    /// presses through and a fixed-size window's transparent corners, and
    /// gives a resizable window its resize area, its corners and a band
    /// about 4 pt outside its edges. Nil when there is none or it can't be
    /// read. Asks no app.
    func window(at point: Point) async -> ScreenWindow?

    /// What Accessibility's hit test finds at `point`, walked up to its
    /// menu or window (`ElementHit.found(at:pid:targetPID:)`); nil when it
    /// isn't `target`'s app's, or the app doesn't answer.
    func element(at point: Point, of target: FocusTarget) async -> ElementHit?

    /// The shared app's Open or Save panel, or the sheets of `target`'s
    /// window, with the app's focus (`PanelMatching.match(_:)`); nil when
    /// none has it. For the capture tracker.
    func panel(of target: FocusTarget) async -> PanelMatch?

    /// Makes `target`'s app frontmost and raises the window.
    func raise(_ target: FocusTarget) async -> RaiseResult

    /// Makes `target`'s app frontmost without raising any of its windows,
    /// so the panel or sheet that has the app's focus stays on top.
    func activate(_ target: FocusTarget) async -> AXStep
}

/// Tells the time input is planned at, which times double and triple
/// clicks, and the time the capture tracker reads at.
public protocol InputClock: Sendable {
    /// The time now.
    func now() -> ContinuousClock.Instant
}

/// What an input injector uses to reach the Mac.
public struct InputDependencies: Sendable {
    /// Posts input.
    public let poster: any InputPosting

    /// Checks and raises the shared window.
    public let focus: any WindowFocusing

    /// Waits between focus checks.
    public let sleeper: any PollSleeper

    /// Times clicks.
    public let clock: any InputClock

    /// Dependencies for an injector.
    public init(
        poster: any InputPosting,
        focus: any WindowFocusing,
        sleeper: any PollSleeper,
        clock: any InputClock
    ) {
        self.poster = poster
        self.focus = focus
        self.sleeper = sleeper
        self.clock = clock
    }
}
