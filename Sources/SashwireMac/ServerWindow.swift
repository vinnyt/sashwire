import AppKit
import CoreGraphics
import Foundation
import SashwireAppCore
import SashwireCore

extension AXWindowFocus {
    /// The window a press at `point` would land on, by the window server's
    /// own hit test (`ServerWindow.window(at:)`). It asks no app.
    public func window(at point: Point) async -> ScreenWindow? {
        await ServerWindow.window(at: point)
    }
}

// Window server reads: the shared window, the window under a press, its
// app's on-screen windows and the active displays, for `AXWindowFocus`.
enum ServerWindow {
    // Window `windowID` as the window server reports it: its number, and
    // its frame and name, each nil when missing.
    static func target(_ windowID: UInt32) -> TargetWindow {
        let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(windowID))
        let info = (list as? [[String: Any]])?.first
        let title = info?[kCGWindowName as String] as? String
        return TargetWindow(windowID: windowID, frame: info.flatMap(frame), title: title)
    }

    // The window a press at `point`, in global points, would land on: the
    // window server's own hit test, the one a posted press meets. It
    // passes through windows that let presses through, such as the Dock's
    // and the screenshot tool's full-display windows away from their bars
    // and the pointer's, and through a fixed-size window's transparent
    // corners. A resizable window's corners and a band about 4 pt outside
    // its edges are its resize area, so they give that window. AppKit
    // counts from the primary display's bottom-left corner, so the point
    // is flipped. On the main actor, as AppKit asks: one window server
    // call, then one list entry, about 0.1 ms here, though the main actor
    // may be held. Nil when no window is there or its number, frame, owner
    // or level can't be read, so a press there is dropped.
    @MainActor
    static func window(at point: Point) -> ScreenWindow? {
        let primary = CGDisplayBounds(CGMainDisplayID())
        let flipped = NSPoint(x: point.x, y: primary.height - point.y)
        let number = NSWindow.windowNumber(at: flipped, belowWindowWithWindowNumber: 0)
        guard number > 0, let windowID = CGWindowID(exactly: number) else {
            return nil
        }

        let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], windowID)
        return ((list as? [[String: Any]])?.first).flatMap(screenWindow)
    }

    // Process `pid`'s on-screen windows. One whose number, frame, owner
    // or level is missing is left out.
    static func windows(ofProcess pid: Int32) -> [ScreenWindow] {
        let list = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        let infos = (list as? [[String: Any]]) ?? []
        return infos.compactMap(screenWindow).filter { $0.ownerPID == pid }
    }

    // The frames of the active displays; none when they can't be listed.
    // The `&` arguments are CoreGraphics' out-parameters, the spec's
    // pointer exception: each pointer lives only for its call.
    static func displayFrames() -> [Rect] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success else {
            return []
        }

        var displays = [CGDirectDisplayID](repeating: kCGNullDirectDisplay, count: Int(count))
        guard CGGetActiveDisplayList(count, &displays, &count) == .success else {
            return []
        }
        return displays.prefix(Int(count)).map { Rect(CGDisplayBounds($0)) }
    }

    // A window list entry as a window; nil when its number, frame, owner
    // or level is missing.
    private static func screenWindow(_ info: [String: Any]) -> ScreenWindow? {
        guard let number = info[kCGWindowNumber as String] as? NSNumber,
            let owner = info[kCGWindowOwnerPID as String] as? NSNumber,
            let layer = info[kCGWindowLayer as String] as? NSNumber, let frame = frame(info)
        else {
            return nil
        }
        return ScreenWindow(
            windowID: number.uint32Value, frame: frame, ownerPID: owner.int32Value,
            layer: layer.intValue)
    }

    // A window list entry's frame; nil when missing.
    private static func frame(_ info: [String: Any]) -> Rect? {
        let bounds = info[kCGWindowBounds as String] as? NSDictionary
        return bounds.flatMap { CGRect(dictionaryRepresentation: $0 as CFDictionary) }.map {
            Rect($0)
        }
    }
}
