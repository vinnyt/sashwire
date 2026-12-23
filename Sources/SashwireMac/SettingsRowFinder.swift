import AppKit
import ApplicationServices
import SashwireAppCore
import SashwireCore
import Synchronization

/// Finds Sashwire's row in System Settings through Accessibility. It only
/// reads: Sashwire never turns its own switch on. Of other apps' rows it
/// compares the switch's identifier, and keeps nothing.
public final class SettingsRowFinder: SettingsRowReading {
    // The row's parts, kept while they answer: finding them reads the
    // page, about 0.15 s, and reading them again takes well under 1 ms.
    // Another process draws the page, and its elements give the number of
    // a window that never shows, so `window` is System Settings' own.
    private struct Parts {
        let window: AXUIElement
        let row: AXUIElement
        let toggle: AXUIElement
        let page: AXUIElement
    }

    // An element to look at, its window, and the page it is in, once it
    // is in one.
    private struct Place {
        let element: AXUIElement
        let window: AXUIElement
        let page: AXUIElement?
    }

    // System Settings names each app's switch after the app, in every
    // language, as seen on macOS 27.3.
    private static let toggleID = "Sashwire_Toggle"

    // Elements looked at before giving up; the page has about 100.
    private static let searchLimit = 1_000

    private let parts = Mutex<Parts?>(nil)

    /// A finder that has found nothing yet.
    public init() {}

    /// The row now, in the page System Settings shows; nil while its
    /// window isn't on screen.
    public func row() async -> SettingsRow? {
        await AccessibilityQueue.run(on: AccessibilityQueue.settings) { [self] in
            parts.withLock { parts in
                if let known = parts, let row = Self.read(known) {
                    return row
                }

                parts = Self.find()
                return parts.flatMap(Self.read)
            }
        }
    }

    /// Scrolls the page until the row is in the middle, or as near as it
    /// goes.
    public func scrollToRow() async {
        await AccessibilityQueue.run(on: AccessibilityQueue.settings) { [self] in
            parts.withLock { parts in
                guard let parts, let row = Self.read(parts),
                    let bar = Self.element(kAXVerticalScrollBarAttribute, of: parts.page),
                    let value = Self.value(kAXValueAttribute, of: bar) as? Double,
                    let content = Self.contentHeight(of: parts.page)
                else {
                    return
                }

                let target = row.centred(from: value, contentHeight: content)
                AXUIElementSetAttributeValue(
                    bar, kAXValueAttribute as CFString, target as CFNumber)
            }
        }
    }

    // The row as its parts are now; nil once one no longer answers.
    private static func read(_ parts: Parts) -> SettingsRow? {
        guard let row = AXElements.Window(element: parts.row).summary(),
            let page = AXElements.Window(element: parts.page).summary(),
            let isOn = value(kAXValueAttribute, of: parts.toggle) as? Bool,
            let windowID = AXElements.Window(element: parts.window).summary()?.windowID,
            isOnScreen(windowID)
        else {
            return nil
        }

        return SettingsRow(
            frame: row.frame, page: page.frame, state: isOn ? .turnedOn : .turnedOff,
            windowID: windowID)
    }

    // Looks through System Settings' windows, nearest elements first. The
    // page is the outermost scroll area around the list.
    private static func find() -> Parts? {
        let running = NSRunningApplication.runningApplications(
            withBundleIdentifier: SettingsWindow.appBundleID)
        guard let pid = running.first?.processIdentifier, let app = AXElements.application(pid)
        else {
            return nil
        }

        var places = elements(kAXWindowsAttribute, of: app).map {
            Place(element: $0, window: $0, page: nil)
        }
        var next = 0
        while next < places.count, next < searchLimit {
            let place = places[next]
            next += 1
            let role = AXElements.Window(element: place.element).role()
            if role == kAXOutlineRole, let page = place.page {
                if let parts = parts(inList: place.element, page: page, window: place.window) {
                    return parts
                }

                continue
            }

            let page = place.page ?? (role == kAXScrollAreaRole ? place.element : nil)
            places += elements(kAXChildrenAttribute, of: place.element).map {
                Place(element: $0, window: place.window, page: page)
            }
        }

        return nil
    }

    // Sashwire's row in `list`: each row holds one cell, with the app's
    // name and its switch.
    private static func parts(
        inList list: AXUIElement, page: AXUIElement, window: AXUIElement
    ) -> Parts? {
        for row in elements(kAXRowsAttribute, of: list) {
            let cells = elements(kAXChildrenAttribute, of: row)
            let toggle = cells.lazy.flatMap { elements(kAXChildrenAttribute, of: $0) }.first {
                AXElements.Window(element: $0).identifier() == toggleID
            }
            if let toggle {
                return Parts(window: window, row: row, toggle: toggle, page: page)
            }
        }

        return nil
    }

    // How tall everything `page` scrolls over is: from the top of its
    // highest child to the bottom of its lowest, its scroll bars aside.
    private static func contentHeight(of page: AXUIElement) -> Double? {
        let frames = elements(kAXChildrenAttribute, of: page).compactMap { child in
            let window = AXElements.Window(element: child)
            return window.role() == kAXScrollBarRole ? nil : window.summary()?.frame
        }
        let top = frames.map(\.origin.y).min()
        let bottom = frames.map { $0.origin.y + $0.size.height }.max()
        return bottom.flatMap { bottom in top.map { bottom - $0 } }
    }

    // Whether the window server shows the window: not while it is
    // minimised or on another Space.
    private static func isOnScreen(_ windowID: UInt32) -> Bool {
        let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], windowID)
        let info = (list as? [[String: Any]])?.first
        return info?[kCGWindowIsOnscreen as String] as? Bool == true
    }

    private static func value(_ attribute: String, of element: AXUIElement) -> CFTypeRef? {
        var raw: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, attribute as CFString, &raw)
        return error == .success ? raw : nil
    }

    private static func element(_ attribute: String, of owner: AXUIElement) -> AXUIElement? {
        value(attribute, of: owner).flatMap(bounded)
    }

    private static func elements(_ attribute: String, of owner: AXUIElement) -> [AXUIElement] {
        let raw = value(attribute, of: owner) as? [AnyObject]
        return (raw ?? []).compactMap(bounded)
    }

    // `raw` as an element that waits at most `messagingTimeout` for System
    // Settings; nil when it isn't one or that can't be set.
    private static func bounded(_ raw: AnyObject) -> AXUIElement? {
        let element: AXUIElement? = typed(raw, typeID: AXUIElementGetTypeID())
        return element.flatMap { element in
            let error = AXUIElementSetMessagingTimeout(element, AXWindowFocus.messagingTimeout)
            return error == .success ? element : nil
        }
    }

    // `raw` as Core Foundation type `T` when its type ID is `typeID`: a
    // Swift cast to a Core Foundation type always succeeds.
    private static func typed<T: AnyObject>(_ raw: AnyObject, typeID: CFTypeID) -> T? {
        CFGetTypeID(raw) == typeID ? raw as? T : nil
    }
}
