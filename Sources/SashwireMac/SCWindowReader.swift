import SashwireAppCore
import SashwireCore
@preconcurrency import ScreenCaptureKit

/// Reads where a window is, and the displays, from ScreenCaptureKit.
public struct SCWindowReader: WindowFrameReading {
    private let scales: ScreenScaleCache

    /// A reader that asks ScreenCaptureKit each time it is read, and takes
    /// each display's scale from `scales`.
    public init(scales: ScreenScaleCache) {
        self.scales = scales
    }

    /// Window `windowID`'s frame, the displays, each with the scale of the
    /// screen showing it, as `scales` last read it, and its app's
    /// on-screen windows. A display no screen shows is left out: its
    /// scale is unknown. Nil when the window isn't on screen. Never waits
    /// for the main actor.
    public func snapshot(windowID: UInt32) async throws(CatalogError) -> WindowSnapshot? {
        let content = try await ShareableContent.onScreen()
        guard let window = content.windows.first(where: { $0.windowID == windowID }) else {
            return nil
        }

        let screens = scales.current()
        let displays = content.displays.compactMap { display in
            screens.displayInfo(id: display.displayID, frame: Rect(display.frame))
        }

        // A window with no owning app lists no app windows.
        let pid = window.owningApplication?.processID
        let appWindows = content.windows.filter { other in
            pid != nil && other.owningApplication?.processID == pid
        }
        let listed = appWindows.map {
            AppWindow(windowID: $0.windowID, frame: Rect($0.frame), layer: $0.windowLayer)
        }
        return WindowSnapshot(frame: Rect(window.frame), displays: displays, appWindows: listed)
    }
}
