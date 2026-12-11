import ApplicationServices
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

    // The window is the one `AXElements.sharedWindow` finds. The three
    // steps run in order whatever each gives; `raiseResult` decides from
    // all three.
    private static func raiseWindow(_ target: FocusTarget) -> RaiseResult {
        guard let (app, window) = AXElements.sharedWindow(target) else {
            return .notFound
        }

        let frontmost = AXElements.set(kAXFrontmostAttribute, of: app)
        let raise = AXElements.step(AXUIElementPerformAction(window, kAXRaiseAction as CFString))
        let main = AXElements.set(kAXMainAttribute, of: window)
        return WindowMatching.raiseResult(frontmost: frontmost, raise: raise, main: main)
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
