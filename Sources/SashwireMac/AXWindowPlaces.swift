import AppKit
import ApplicationServices
import SashwireAppCore

/// Reads why a window off screen isn't on the Mac's screen: whether its
/// app is hidden, from AppKit, and whether the window is minimised, from
/// Accessibility. It only reads; `CatalogPlaces` decides where the window
/// is. Accessibility calls run on a serial queue of their own, and every
/// element waits at most `AXWindowFocus.messagingTimeout` for its app, so
/// a hung app adds at most that to a list.
public struct AXWindowPlaces: PlaceReading {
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
            Self.minimisedState(target)
        }
    }

    // Whether AppKit says the app with process ID `pid` is hidden.
    @MainActor
    private static func appIsHidden(_ pid: Int32) -> Bool {
        NSRunningApplication(processIdentifier: pid)?.isHidden ?? false
    }

    // `.unknown` when the window isn't found, or its minimised state
    // can't be read or isn't a boolean. The `&` argument is
    // Accessibility's out-parameter, the spec's pointer exception: it
    // lives only for its call.
    private static func minimisedState(_ target: FocusTarget) -> MinimisedState {
        guard let window = AXElements.sharedWindow(target)?.window else {
            return .unknown
        }

        var raw: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(
            window, kAXMinimizedAttribute as CFString, &raw)
        guard error == .success, let isMinimised = raw as? Bool else {
            return .unknown
        }

        return isMinimised ? .minimised : .notMinimised
    }
}
