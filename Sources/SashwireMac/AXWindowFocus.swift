import ApplicationServices
import CoreGraphics
import Dispatch
import Foundation
import SashwireAppCore
import SashwireCore

/// Checks and raises the shared window through Accessibility, and reads
/// the panel or sheet shown with it and what lies under a press. Calls run
/// on serial queues of their own, the tracker's apart, and every element
/// waits at most `messagingTimeout` for its app, so a hung app can't stall
/// a session. `PanelMatching`, `WindowMatching` and `ElementHit` decide,
/// and choose what is read.
public struct AXWindowFocus: WindowFocusing {
    /// The longest, in seconds, each Accessibility message waits for an
    /// app's answer before it fails (macOS's default is 6 s). A press's
    /// whole focus wait is bounded by the injector's deadline, which drops
    /// the press once it passes.
    public static let messagingTimeout: Float = 0.2

    /// A checker that asks Accessibility each time.
    public init() {}

    /// Whether `target`, or the panel or sheet shown with it, is its app's
    /// focused window and the app is frontmost, as
    /// `PanelMatching.focus(targetPID:reads:)` decides.
    public func state(of target: FocusTarget) async -> FocusReport {
        await AccessibilityQueue.run {
            PanelMatching.focus(targetPID: target.pid, reads: AXFocusReads(target: target))
        }
    }

    /// Makes `target`'s app frontmost, raises the window and makes it
    /// main. The window is the one `WindowMatching.raiseTarget` picks.
    public func raise(_ target: FocusTarget) async -> RaiseResult {
        await AccessibilityQueue.run { Self.raiseWindow(target) }
    }

    /// Makes `target`'s app frontmost, raising none of its windows.
    public func activate(_ target: FocusTarget) async -> AXStep {
        await AccessibilityQueue.run {
            AXElements.application(target.pid).map { AXElements.set(kAXFrontmostAttribute, of: $0) }
                ?? .failed
        }
    }

    /// The panel or sheets shown with `target`'s window, as
    /// `PanelMatching.match(_:)` decides, read on the tracker's queue.
    public func panel(of target: FocusTarget) async -> PanelMatch? {
        await AccessibilityQueue.run(on: AccessibilityQueue.tracker) {
            PanelMatching.match(AXFocusReads(target: target))
        }
    }

    /// What Accessibility's hit test finds at `point`, read on a press's
    /// queue (`ElementHit.found(at:pid:targetPID:)`).
    public func element(at point: Point, of target: FocusTarget) async -> ElementHit? {
        await AccessibilityQueue.run { AXElements.element(at: point, targetPID: target.pid) }
    }

    // An app that can't be asked lists no windows, which `raiseTarget`
    // turns into no target. The three steps run in order whatever each
    // gives; `raiseResult` decides from all three.
    private static func raiseWindow(_ target: FocusTarget) -> RaiseResult {
        let shared = ServerWindow.target(target.windowID)
        let app = AXElements.application(target.pid)
        let list = app.map { AXElements.windows(of: $0) } ?? .failed
        let index = WindowMatching.raiseTarget(target: shared, windows: list.read)
        guard let app, let index, list.elements.indices.contains(index) else {
            return .notFound
        }

        let window = list.elements[index]
        let frontmost = AXElements.set(kAXFrontmostAttribute, of: app)
        let raise = AXElements.step(AXUIElementPerformAction(window, kAXRaiseAction as CFString))
        let main = AXElements.set(kAXMainAttribute, of: window)
        return WindowMatching.raiseResult(frontmost: frontmost, raise: raise, main: main)
    }
}

// Serial queues for Accessibility calls, so a slow app holds one, not a
// pooled thread: a press's calls on `input`, the tracker's on `tracker`.
private enum AccessibilityQueue {
    static let input = DispatchQueue(label: "org.vinnyt.sashwire.accessibility")
    static let tracker = DispatchQueue(label: "org.vinnyt.sashwire.accessibility.tracker")

    // `work`'s result, run on `queue`.
    static func run<Value: Sendable>(
        on queue: DispatchQueue = input, _ work: @escaping @Sendable () -> Value
    ) async -> Value {
        await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: work())
            }
        }
    }
}

// An Accessibility window's window server number, through the
// undocumented `_AXUIElementGetWindow` (CAS-66), long used by window
// managers: a window's Accessibility title can differ from the window
// server's ("Activity Monitor – All Processes"), and can't tell native
// tabs apart. Looked up at run time, not linked: without it every number
// is unknown, and `WindowMatching` falls back to frame and title.
private enum WindowNumber {
    private typealias GetWindow =
        @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError

    // The call, looked up once; nil when this macOS doesn't have it.
    private static let getWindow: GetWindow? = {
        // dlfcn.h's `RTLD_DEFAULT`, a macro Swift can't import: search
        // every loaded image.
        let defaultSearch = UnsafeMutableRawPointer(bitPattern: -2)
        guard let symbol = dlsym(defaultSearch, "_AXUIElementGetWindow") else {
            return nil
        }
        return unsafeBitCast(symbol, to: GetWindow.self)
    }()

    // `window`'s number; nil when the call is missing or fails, or gives
    // the null window number, never a guess.
    static func of(_ window: AXUIElement) -> UInt32? {
        var number = kCGNullWindowID
        guard let getWindow, getWindow(window, &number) == .success,
            number != kCGNullWindowID
        else {
            return nil
        }
        return number
    }
}

// The reads a focus decision makes, through Accessibility and the window
// server, each only when `PanelMatching` asks.
private struct AXFocusReads: FocusReads {
    let target: FocusTarget

    func frontmost() -> AXRead<Int32> {
        AXElements.frontmostPID()
    }

    func shared() -> TargetWindow {
        ServerWindow.target(target.windowID)
    }

    func focusedWindow() -> AXRead<AXElements.Window> {
        AXElements.application(target.pid).map { AXElements.focusedWindow(of: $0) } ?? .failed
    }

    func appWindows() -> [ScreenWindow] {
        ServerWindow.windows(ofProcess: target.pid)
    }

    func displays() -> [Rect] {
        ServerWindow.displayFrames()
    }
}

// What one attribute read gave: its value; none, as the app answered; no
// such attribute on the element; or any other error, or a timeout.
private enum Attribute {
    case value(CFTypeRef)
    case noValue
    case unsupported
    case failed
}

// An app's windows in Accessibility's order, and their summaries in the
// same order.
private struct WindowList {
    // A read that failed: no windows.
    static var failed: WindowList {
        WindowList(elements: [], read: .failed)
    }

    let elements: [AXUIElement]
    let read: AXRead<[WindowSummary]>
}

// What a title read gave: a title (nil for none), or a failure.
private enum TitleRead {
    case title(String?)
    case failed
}

// Accessibility reads and writes, each mapped to its raw outcome. The `&`
// arguments are Accessibility's out-parameters, the spec's pointer
// exception: each pointer lives only for its call.
private enum AXElements {
    // The app with process ID `pid`; nil when its timeout can't be set.
    static func application(_ pid: Int32) -> AXUIElement? {
        bounded(AXUIElementCreateApplication(pid))
    }

    // The frontmost app's process ID, from the system-wide element. Its
    // timeout also becomes this process's default for every element.
    static func frontmostPID() -> AXRead<Int32> {
        guard let systemWide = bounded(AXUIElementCreateSystemWide()) else {
            return .failed
        }

        switch copy(kAXFocusedApplicationAttribute, of: systemWide) {
        case .value(let raw):
            var pid: pid_t = 0
            guard let app = element(raw), AXUIElementGetPid(app, &pid) == .success else {
                return .failed
            }
            return .value(pid)
        case .noValue:
            return .noValue
        case .unsupported, .failed:
            return .failed
        }
    }

    // `app`'s focused window.
    static func focusedWindow(of app: AXUIElement) -> AXRead<Window> {
        switch copy(kAXFocusedWindowAttribute, of: app) {
        case .value(let raw):
            return element(raw).map { .value(Window(element: $0)) } ?? .failed
        case .noValue:
            return .noValue
        case .unsupported, .failed:
            return .failed
        }
    }

    // What Accessibility's hit test finds at `point` from the system-wide
    // element, walked up by `ElementHit.found`; nil when nothing is there
    // or the app doesn't answer in time.
    static func element(at point: Point, targetPID: Int32) -> ElementHit? {
        var raw: AXUIElement?
        var pid: pid_t = 0
        guard let systemWide = bounded(AXUIElementCreateSystemWide()),
            AXUIElementCopyElementAtPosition(systemWide, Float(point.x), Float(point.y), &raw)
                == .success,
            let found = raw.flatMap(bounded), AXUIElementGetPid(found, &pid) == .success
        else {
            return nil
        }
        return ElementHit.found(at: Window(element: found), pid: pid, targetPID: targetPID)
    }

    // `app`'s windows. One that isn't an element, or whose frame or title
    // can't be read, fails the whole read, so an index into the summaries
    // is always an index into the elements.
    static func windows(of app: AXUIElement) -> WindowList {
        switch copy(kAXWindowsAttribute, of: app) {
        case .value(let raw):
            guard let items = raw as? [AnyObject] else {
                return .failed
            }

            var elements: [AXUIElement] = []
            var summaries: [WindowSummary] = []
            for item in items {
                guard let window = element(item), let summary = summary(of: window) else {
                    return .failed
                }
                elements.append(window)
                summaries.append(summary)
            }
            return WindowList(elements: elements, read: .value(summaries))
        case .noValue:
            return WindowList(elements: [], read: .noValue)
        case .unsupported, .failed:
            return .failed
        }
    }

    // Sets boolean `attribute` of `element` to true.
    static func set(_ attribute: String, of element: AXUIElement) -> AXStep {
        step(AXUIElementSetAttributeValue(element, attribute as CFString, true as CFBoolean))
    }

    // A write or action's outcome.
    static func step(_ error: AXError) -> AXStep {
        error == .success ? .succeeded : .failed
    }

    // `window`'s frame, title and number; nil when its frame can't be read
    // or its title read fails. A number that can't be read is nil.
    private static func summary(of window: AXUIElement) -> WindowSummary? {
        guard let frame = frame(of: window), case .title(let title) = title(of: window) else {
            return nil
        }
        return WindowSummary(frame: Rect(frame), title: title, windowID: WindowNumber.of(window))
    }

    // Attribute `attribute` of `element`; nil when it can't be read.
    private static func read(_ attribute: String, of element: AXUIElement) -> CFTypeRef? {
        guard case .value(let raw) = copy(attribute, of: element) else {
            return nil
        }
        return raw
    }

    // `window`'s frame, from its position, then its size; nil when either
    // can't be read.
    private static func frame(of window: AXUIElement) -> CGRect? {
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard let position = geometry(kAXPositionAttribute, of: window),
            let extent = geometry(kAXSizeAttribute, of: window),
            AXValueGetValue(position, .cgPoint, &origin), AXValueGetValue(extent, .cgSize, &size)
        else {
            return nil
        }
        return CGRect(origin: origin, size: size)
    }

    // No title, or no title attribute, is nil. A failed read, or a value
    // that isn't a string, fails (closed).
    private static func title(of window: AXUIElement) -> TitleRead {
        switch copy(kAXTitleAttribute, of: window) {
        case .value(let raw):
            guard let title = raw as? String else {
                return .failed
            }
            return .title(title)
        case .noValue, .unsupported:
            return .title(nil)
        case .failed:
            return .failed
        }
    }

    // Attribute `attribute` of `element` as an `AXValue`; nil when it
    // can't be read or isn't one.
    private static func geometry(_ attribute: String, of element: AXUIElement) -> AXValue? {
        read(attribute, of: element).flatMap { typed($0, typeID: AXValueGetTypeID()) }
    }

    private static func copy(_ attribute: String, of element: AXUIElement) -> Attribute {
        var raw: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, attribute as CFString, &raw)
        switch (error, raw) {
        case (.success, let raw?):
            return .value(raw)
        case (.noValue, _):
            return .noValue
        case (.attributeUnsupported, _):
            return .unsupported
        default:
            return .failed
        }
    }

    // `raw` as an element with its timeout set; nil when it isn't one or
    // its timeout can't be set.
    private static func element(_ raw: CFTypeRef) -> AXUIElement? {
        let element: AXUIElement? = typed(raw, typeID: AXUIElementGetTypeID())
        return element.flatMap(bounded)
    }

    // `element` once it waits at most `messagingTimeout` for its app; nil
    // when the timeout can't be set, so no call on it can wait longer.
    private static func bounded(_ element: AXUIElement) -> AXUIElement? {
        let error = AXUIElementSetMessagingTimeout(element, AXWindowFocus.messagingTimeout)
        return error == .success ? element : nil
    }

    // `raw` as Core Foundation type `T` when its type ID is `typeID`: a
    // Swift cast to a Core Foundation type always succeeds.
    private static func typed<T: AnyObject>(_ raw: CFTypeRef, typeID: CFTypeID) -> T? {
        guard CFGetTypeID(raw) == typeID else {
            return nil
        }
        return raw as? T
    }
}

extension AXElements {
    // An element Accessibility reports, a window or any element under a
    // press, read an attribute at a time through `AXElements`' reads.
    struct Window: AXWindowNode {
        let element: AXUIElement

        func summary() -> WindowSummary? {
            AXElements.summary(of: element)
        }

        func role() -> String? {
            AXElements.read(kAXRoleAttribute, of: element) as? String
        }

        func identifier() -> String? {
            AXElements.read(kAXIdentifierAttribute, of: element) as? String
        }

        func parent() -> Window? {
            AXElements.read(kAXParentAttribute, of: element).flatMap(AXElements.element).map {
                Window(element: $0)
            }
        }
    }
}
