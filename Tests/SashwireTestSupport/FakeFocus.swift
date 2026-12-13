import SashwireAppCore
import SashwireCore
import Synchronization

/// A call a `FakeFocus` answered.
public enum FocusCall: Equatable, Sendable {
    /// `state(of:)`.
    case state

    /// `raise(_:)`.
    case raise

    /// `activate(_:)`.
    case activate
}

/// A `WindowFocusing` that answers from a script and records each call.
public final class FakeFocus: WindowFocusing {
    /// A frame covering every point a test maps a press to: with the
    /// shared window there, it takes every press.
    public static let anywhere = Rect(
        origin: Point(x: -1_000_000, y: -1_000_000),
        size: Size(width: 2_000_000, height: 2_000_000))

    /// The gate every `raise` passes before it answers. A held gate keeps
    /// raises waiting, even when their task is cancelled, as a real
    /// Accessibility call would; a test waits for arrivals and releases it.
    public let raiseGate: Gate

    /// The gate every Accessibility read at a point passes before it
    /// answers, as `raiseGate` does for raises.
    public let elementGate: Gate

    /// The gate every window server read at a point passes before it
    /// answers, as a read waiting for the main actor would.
    public let windowGate: Gate

    private let states: Mutex<[FocusState]>
    private let then: FocusState
    private let window: Rect?
    private let match: PanelMatch?
    private let raiseResult: RaiseResult
    private let activateResult: AXStep
    private let panels: Mutex<[PanelMatch?]>
    private let windows: [ScreenWindow]?
    private let laterWindows: [ScreenWindow]?
    private let hitTime: Duration
    private let element: ElementHit?
    private let windowReads = Mutex(0)
    private let checked = Mutex<FocusTarget?>(nil)
    private let checkedList = Mutex<[FocusTarget]>([])
    private let elementReads = Mutex(0)
    private let clock: FakeInputClock?
    private let callTime: Duration
    private let callList = WaitableList<FocusCall>()

    /// Focus checks answer `states` in order, then `then` for good, each
    /// with `match` shown with the window. A hit test at a point answers
    /// the first of `windows`, front to back, whose frame holds it; by
    /// default, of `match`'s windows over the shared window at `window`
    /// (none when nil), all the last-checked target's, on layer 0. From
    /// the second on it answers from `laterWindows` instead, if given.
    /// Asking Accessibility there answers `element`, after waiting at a
    /// gate in `elements` mode. Raises answer
    /// `raise`, after waiting at a gate in `raises` mode, and activations
    /// answer `activate`. Each of these calls moves `clock`, if given, on
    /// by `callTime` before it answers, as a slow app would, and each hit
    /// read by `hitTime`, after waiting at a gate in `hits` mode.
    /// Reads of the panel or sheet shown with the window answer `panels`
    /// in order, the last for good; with none, there is none. They aren't
    /// listed in `calls`.
    public init(
        states: [FocusState],
        then: FocusState = .focused,
        window: Rect? = anywhere,
        match: PanelMatch? = nil,
        raise: RaiseResult = .raised,
        raises: Gate.Mode = .open,
        activate: AXStep = .succeeded,
        panels: [PanelMatch?] = [],
        windows: [ScreenWindow]? = nil,
        laterWindows: [ScreenWindow]? = nil,
        element: ElementHit? = nil,
        elements: Gate.Mode = .open,
        clock: FakeInputClock? = nil,
        callTime: Duration = .zero,
        hitTime: Duration = .zero,
        hits: Gate.Mode = .open
    ) {
        self.states = Mutex(states)
        self.then = then
        self.window = window
        self.match = match
        raiseResult = raise
        activateResult = activate
        self.panels = Mutex(panels)
        self.windows = windows
        self.laterWindows = laterWindows
        self.element = element
        self.hitTime = hitTime
        raiseGate = Gate(raises, onCancel: .keepsWaiting)
        elementGate = Gate(elements, onCancel: .keepsWaiting)
        windowGate = Gate(hits, onCancel: .keepsWaiting)
        self.clock = clock
        self.callTime = callTime
    }

    /// The calls answered or waiting, in order.
    public var calls: [FocusCall] {
        callList.elements
    }

    /// Every target `state(of:)` was asked about, in order.
    public var checkedTargets: [FocusTarget] {
        checkedList.withLock { $0 }
    }

    /// How many times the window server was asked for a window at a
    /// point.
    public var windowReadCount: Int {
        windowReads.withLock { $0 }
    }

    /// How many times Accessibility was asked what lies at a point.
    public var elementReadCount: Int {
        elementReads.withLock { $0 }
    }

    /// The next scripted state, with the scripted window and match,
    /// `callTime` later.
    public func state(of target: FocusTarget) async -> FocusReport {
        callList.append(.state)
        checked.withLock { $0 = target }
        checkedList.withLock { $0.append(target) }
        clock?.advance(by: callTime)
        let state = states.withLock { states in
            states.isEmpty ? then : states.removeFirst()
        }
        return FocusReport(state: state, match: match)
    }

    /// The first scripted window holding `point`, or the first of the
    /// default ones, once past `windowGate`, `hitTime` later. Not listed
    /// in `calls`.
    public func window(at point: Point) async -> ScreenWindow? {
        let read = windowReads.withLock { reads in
            reads += 1
            return reads
        }
        await windowGate.pass()
        clock?.advance(by: hitTime)
        let listed = read > 1 ? laterWindows ?? windows : windows
        return (listed ?? defaultWindows).first { Self.holds($0.frame, point) }
    }

    /// The scripted element, once past `elementGate`, `hitTime` later.
    /// Not listed in `calls`.
    public func element(at _: Point, of _: FocusTarget) async -> ElementHit? {
        elementReads.withLock { $0 += 1 }
        await elementGate.pass()
        clock?.advance(by: hitTime)
        return element
    }

    /// Waits at `raiseGate`, then answers the scripted result `callTime`
    /// later.
    public func raise(_: FocusTarget) async -> RaiseResult {
        callList.append(.raise)
        await raiseGate.pass()
        clock?.advance(by: callTime)
        return raiseResult
    }

    /// Answers the scripted activation `callTime` later.
    public func activate(_: FocusTarget) async -> AXStep {
        callList.append(.activate)
        clock?.advance(by: callTime)
        return activateResult
    }

    /// The next scripted panel or sheet.
    public func panel(of _: FocusTarget) async -> PanelMatch? {
        panels.withLock { panels in
            guard panels.count > 1 else {
                return panels.first.flatMap { $0 }
            }
            return panels.removeFirst()
        }
    }

    // `match`'s windows over the shared window at `window`, of the app
    // last checked: the default hit-test answers. None before a check.
    private var defaultWindows: [ScreenWindow] {
        guard let target = checked.withLock({ $0 }) else {
            return []
        }

        let frames = match?.frames ?? []
        let numbers = match?.windowIDs ?? []
        let matched = zip(frames, numbers).map { frame, number in
            ScreenWindow(windowID: number ?? 0, frame: frame, ownerPID: target.pid, layer: 0)
        }
        let shared = window.map {
            ScreenWindow(windowID: target.windowID, frame: $0, ownerPID: target.pid, layer: 0)
        }
        return matched + (shared.map { [$0] } ?? [])
    }

    // Whether `frame` holds `point`, its right and bottom edges outside.
    private static func holds(_ frame: Rect, _ point: Point) -> Bool {
        point.x >= frame.origin.x && point.x < frame.origin.x + frame.size.width
            && point.y >= frame.origin.y && point.y < frame.origin.y + frame.size.height
    }
}
