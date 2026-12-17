import AppKit
import ApplicationServices
import SashwireAppCore

/// Reads why a window off screen isn't on the Mac's screen: whether its
/// app is hidden, from AppKit, and whether the window is minimised, from
/// Accessibility. As `WindowBringing`, it also takes a window out of the
/// Dock and puts it back, and unhides and hides its app. It only reads
/// and writes; `CatalogPlaces` decides where the window is, and
/// `WindowBringer` what to change. Accessibility calls run on a serial
/// queue of their own, and each message waits at most
/// `AXWindowFocus.messagingTimeout` for its app. A list reads each app's
/// window list once (`minimisedStates(of:)`): a hung app fails that read
/// after about one timeout, while a slow one costs that read's messages,
/// a few for each of the app's windows.
public struct AXWindowPlaces: PlaceReading {
    // One of an app's Accessibility windows, and what matches it to a
    // window server window.
    private typealias AppWindow = (element: AXUIElement, summary: WindowSummary)

    /// A reader that asks AppKit and Accessibility each time.
    public init() {}

    /// Whether the app with process ID `pid` is hidden; false when no such
    /// app runs. Read on the main actor, as AppKit asks.
    public func isHidden(pid: Int32) async -> Bool {
        await Self.appIsHidden(pid)
    }

    /// Whether `target`'s window is minimised, read on the places queue.
    /// The window is the one a raise picks (`AXElements.sharedWindow`).
    public func minimisedState(of target: FocusTarget) async -> MinimisedState {
        await AccessibilityQueue.run(on: AccessibilityQueue.places) {
            AXElements.sharedWindow(target).map { Self.minimisedState(of: $0.window) } ?? .unknown
        }
    }

    /// Whether each of `targets`' windows, all of the first one's app, is
    /// minimised, read on the places queue from one read of the app's
    /// window list. Each window is the one a raise would pick
    /// (`WindowMatching.raiseTarget`). A window that isn't found is left
    /// out; all are when the list can't be read.
    public func minimisedStates(of targets: [FocusTarget]) async -> [UInt32: MinimisedState] {
        await AccessibilityQueue.run(on: AccessibilityQueue.places) {
            Self.minimisedStates(targets)
        }
    }

    // Whether AppKit says the app with process ID `pid` is hidden.
    @MainActor
    private static func appIsHidden(_ pid: Int32) -> Bool {
        NSRunningApplication(processIdentifier: pid)?.isHidden ?? false
    }

    // The app's windows are read once; each target is then matched to one
    // of them, and only its minimised state is read.
    private static func minimisedStates(_ targets: [FocusTarget]) -> [UInt32: MinimisedState] {
        guard let pid = targets.first?.pid, let windows = windows(ofProcess: pid) else {
            return [:]
        }

        let summaries = AXRead.value(windows.map(\.summary))
        var states: [UInt32: MinimisedState] = [:]
        for target in targets {
            let shared = ServerWindow.target(target.windowID)
            guard let index = WindowMatching.raiseTarget(target: shared, windows: summaries),
                windows.indices.contains(index)
            else {
                continue
            }

            states[target.windowID] = minimisedState(of: windows[index].element)
        }
        return states
    }

    // Process `pid`'s Accessibility windows, in Accessibility's order. Nil
    // when the app can't be asked or its window list can't be read, or
    // when one of them isn't an element or its frame or title can't be
    // read, as `AXElements.sharedWindow` fails then too. The `&` argument
    // is Accessibility's out-parameter, the spec's pointer exception: it
    // lives only for its call.
    private static func windows(ofProcess pid: Int32) -> [AppWindow]? {
        var raw: CFTypeRef?
        guard let app = AXElements.application(pid),
            AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &raw) == .success,
            let items = raw as? [AnyObject]
        else {
            return nil
        }

        var windows: [AppWindow] = []
        for item in items {
            guard let element = boundedElement(item),
                let summary = AXElements.Window(element: element).summary()
            else {
                return nil
            }
            windows.append((element, summary))
        }
        return windows
    }

    // `raw` as an element that waits at most `messagingTimeout` for its
    // app; nil when it isn't an element or its timeout can't be set. The
    // type ID is checked because a Swift cast to a Core Foundation type
    // always succeeds.
    private static func boundedElement(_ raw: AnyObject) -> AXUIElement? {
        guard CFGetTypeID(raw) == AXUIElementGetTypeID(), let element: AXUIElement = cast(raw),
            AXUIElementSetMessagingTimeout(element, AXWindowFocus.messagingTimeout) == .success
        else {
            return nil
        }
        return element
    }

    // `raw` as `T`, whose type ID the caller checked.
    private static func cast<T: AnyObject>(_ raw: AnyObject) -> T? {
        raw as? T
    }

    // `.unknown` when `window`'s minimised state can't be read or isn't a
    // boolean. The `&` argument is Accessibility's out-parameter, the
    // spec's pointer exception: it lives only for its call.
    private static func minimisedState(of window: AXUIElement) -> MinimisedState {
        var raw: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(
            window, kAXMinimizedAttribute as CFString, &raw)
        guard error == .success, let isMinimised = raw as? Bool else {
            return .unknown
        }

        return isMinimised ? .minimised : .notMinimised
    }
}

extension AXWindowPlaces: WindowBringing {
    /// Takes `target`'s window out of the Dock, on the places queue. The
    /// window is the one a raise picks (`AXElements.sharedWindow`).
    public func unminimise(_ target: FocusTarget) async -> AXStep {
        await AccessibilityQueue.run(on: AccessibilityQueue.places) {
            Self.setMinimised(of: target, to: false as CFBoolean)
        }
    }

    /// Minimises `target`'s window to the Dock, on the places queue. The
    /// window is the one a raise picks (`AXElements.sharedWindow`).
    public func minimise(_ target: FocusTarget) async -> AXStep {
        await AccessibilityQueue.run(on: AccessibilityQueue.places) {
            Self.setMinimised(of: target, to: true as CFBoolean)
        }
    }

    /// Unhides the app with process ID `pid`, on the main actor, as AppKit
    /// asks.
    public func unhide(pid: Int32) async -> AXStep {
        await Self.unhideApp(pid)
    }

    /// Hides the app with process ID `pid`, on the main actor, as AppKit
    /// asks.
    public func hide(pid: Int32) async -> AXStep {
        await Self.hideApp(pid)
    }

    // Sets `target`'s window's minimised attribute to `value`; `.failed`
    // when the window isn't found.
    private static func setMinimised(of target: FocusTarget, to value: CFBoolean) -> AXStep {
        guard let window = AXElements.sharedWindow(target)?.window else {
            return .failed
        }
        return AXElements.step(
            AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, value))
    }

    // `.failed` when no app with process ID `pid` runs, or AppKit says it
    // couldn't unhide it.
    @MainActor
    private static func unhideApp(_ pid: Int32) -> AXStep {
        guard let app = NSRunningApplication(processIdentifier: pid), app.unhide() else {
            return .failed
        }
        return .succeeded
    }

    // `.failed` when no app with process ID `pid` runs, or AppKit says it
    // couldn't hide it.
    @MainActor
    private static func hideApp(_ pid: Int32) -> AXStep {
        guard let app = NSRunningApplication(processIdentifier: pid), app.hide() else {
            return .failed
        }
        return .succeeded
    }
}
