import ApplicationServices
import SashwireAppCore
import SashwireCore

/// Reads, moves and resizes the shared window through Accessibility, for
/// `WindowFitter`. Calls run on a serial queue of their own, apart from a
/// press's and the tracker's, and every element waits at most
/// `AXWindowFocus.messagingTimeout` for its app. The window is the one a
/// raise picks (`AXElements.sharedWindow`).
public struct AXWindowResizer: WindowResizing {
    /// A resizer that asks Accessibility each time.
    public init() {}

    /// `target`'s window's frame, and whether its size can be set.
    public func frame(of target: FocusTarget) async -> AXWindowFrame? {
        await AccessibilityQueue.run(on: AccessibilityQueue.frames) {
            guard let window = AXElements.sharedWindow(target)?.window,
                let frame = AXElements.frame(of: window)
            else {
                return nil
            }

            let resizable = AXElements.isSettable(kAXSizeAttribute, of: window)
            return AXWindowFrame(frame: Rect(frame), isResizable: resizable)
        }
    }

    /// Moves `target`'s window, then resizes it, whatever the move gave,
    /// then reads its frame again.
    public func setFrame(_ frame: Rect, of target: FocusTarget) async -> Rect? {
        await AccessibilityQueue.run(on: AccessibilityQueue.frames) {
            guard let window = AXElements.sharedWindow(target)?.window else {
                return nil
            }

            _ = AXElements.move(window, to: frame.origin)
            _ = AXElements.resize(window, to: frame.size)
            return AXElements.frame(of: window).map(Rect.init)
        }
    }
}
