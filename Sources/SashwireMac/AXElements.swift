import ApplicationServices
import CoreGraphics
import Dispatch
import Foundation
import SashwireAppCore
import SashwireCore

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
// arguments are Accessibility's out-parameters, and the point or size
// `AXValueCreate` copies, the spec's pointer exception: each pointer
// lives only for its call.
enum AXElements {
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

    // The app with `target`'s process ID, and its window that is the
    // shared one, as `WindowMatching.raiseTarget` picks it; nil when none
    // is. An app that can't be asked lists no windows, which
    // `raiseTarget` turns into no target.
    static func sharedWindow(_ target: FocusTarget) -> (app: AXUIElement, window: AXUIElement)? {
        let shared = ServerWindow.target(target.windowID)
        let app = application(target.pid)
        let list = app.map { windows(of: $0) } ?? .failed
        let index = WindowMatching.raiseTarget(target: shared, windows: list.read)
        guard let app, let index, list.elements.indices.contains(index) else {
            return nil
        }

        return (app, list.elements[index])
    }

    // `app`'s windows. One that isn't an element, or whose frame or title
    // can't be read, fails the whole read, so an index into the summaries
    // is always an index into the elements.
    private static func windows(of app: AXUIElement) -> WindowList {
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

    // Moves `window`'s top-left corner to `origin`, in global points.
    private static func move(_ window: AXUIElement, to origin: Point) -> AXStep {
        var point = CGPoint(x: origin.x, y: origin.y)
        guard let value = AXValueCreate(.cgPoint, &point) else {
            return .failed
        }
        return step(AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value))
    }

    // Sets `window`'s size to `size`, in points.
    private static func resize(_ window: AXUIElement, to size: Size) -> AXStep {
        var extent = CGSize(width: size.width, height: size.height)
        guard let value = AXValueCreate(.cgSize, &extent) else {
            return .failed
        }
        return step(AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, value))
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

// The shared window's frame and sizing, and writes to it, for
// `AXWindowResizer`.
extension AXElements {
    // Whether a window is in macOS's full-screen mode. AppKit's windows
    // answer it; the SDK has no constant for it.
    private static let fullScreenAttribute = "AXFullScreen"

    // `target`'s window's frame, sizing and full-screen state; nil when
    // the window isn't found or its frame can't be read. A full-screen
    // state that can't be read counts as not full screen.
    fileprivate static func sizedFrame(of target: FocusTarget) -> AXWindowFrame? {
        guard let window = sharedWindow(target)?.window, let frame = frame(of: window) else {
            return nil
        }

        let isFullScreen = read(fullScreenAttribute, of: window) as? Bool == true
        return AXWindowFrame(
            frame: Rect(frame), sizing: sizing(of: window), isFullScreen: isFullScreen)
    }

    // Moves `target`'s window to `origin`, then, given a size, resizes
    // it; then reads its frame. `.gone` when the window server no longer
    // has the window; `.unanswered` when Accessibility can't find or read
    // it now.
    fileprivate static func write(_ origin: Point, _ size: Size?, to target: FocusTarget)
        -> WindowWrite
    {
        guard let window = sharedWindow(target)?.window else {
            return ServerWindow.target(target.windowID).frame == nil ? .gone : .unanswered
        }

        _ = move(window, to: origin)
        if let size {
            _ = resize(window, to: size)
        }
        return frame(of: window).map { .frame(Rect($0)) } ?? .unanswered
    }

    // Whether `window`'s size can be set: `.unknown` when Accessibility
    // can't say.
    private static func sizing(of window: AXUIElement) -> WindowSizing {
        var settable = DarwinBoolean(false)
        let error = AXUIElementIsAttributeSettable(window, kAXSizeAttribute as CFString, &settable)
        guard error == .success else {
            return .unknown
        }
        return settable.boolValue ? .resizable : .fixed
    }
}

/// Reads, moves and resizes the shared window through Accessibility, for
/// `WindowFitter`. Calls run on a serial queue of their own, apart from a
/// press's and the tracker's, and every element waits at most
/// `AXWindowFocus.messagingTimeout` for its app. The window is the one a
/// raise picks (`AXElements.sharedWindow`).
public struct AXWindowResizer: WindowResizing {
    /// A resizer that asks Accessibility each time.
    public init() {}

    /// `target`'s window's frame, whether its size can be set, and
    /// whether it is in full screen.
    public func frame(of target: FocusTarget) async -> AXWindowFrame? {
        await AccessibilityQueue.run(on: AccessibilityQueue.frames) {
            AXElements.sizedFrame(of: target)
        }
    }

    /// Moves `target`'s window, then resizes it, whatever the move gave,
    /// then reads its frame again.
    public func setFrame(_ frame: Rect, of target: FocusTarget) async -> WindowWrite {
        await AccessibilityQueue.run(on: AccessibilityQueue.frames) {
            AXElements.write(frame.origin, frame.size, to: target)
        }
    }

    /// Moves `target`'s window, then reads its frame again.
    public func setOrigin(_ origin: Point, of target: FocusTarget) async -> WindowWrite {
        await AccessibilityQueue.run(on: AccessibilityQueue.frames) {
            AXElements.write(origin, nil, to: target)
        }
    }
}
