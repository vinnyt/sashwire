import SashwireCore

// Shows the drag helper for one setup step and keeps it beside System
// Settings while that step is current.
//
// The helper closes when its step is no longer current, or when System
// Settings closes after it was seen open since `show`: System Settings is
// slow to open, so a first look that finds it not running doesn't count.
// When the person closes the helper, it is forgotten until the next
// `show`. Frames and origins are in AppKit space (bottom-left origin,
// y up).
@MainActor
final class HelperTracker {
    // The helper as shown: its step and origin, and whether System
    // Settings was seen open since `show`.
    private struct Shown {
        let step: SetupStep
        var origin: Point
        var sawSettings: Bool
    }

    private let helper: any DragHelperShowing
    private let finder: any SettingsWindowFinding

    // Nil while the helper is closed.
    private var shown: Shown?

    init(helper: any DragHelperShowing, finder: any SettingsWindowFinding) {
        self.helper = helper
        self.finder = finder
    }

    // The helper's frame, in AppKit space; nil while it is closed.
    var frame: Rect? {
        shown.map { Rect(origin: $0.origin, size: helper.size) }
    }

    // Shows the helper for `step`, saying `text`, beside System Settings,
    // else beside the setup window at `setupFrame` (AppKit space). Showing
    // again places it anew. The text comes first: it sets the size the
    // helper is placed at.
    func show(for step: SetupStep, text: HelperText, setupFrame: Rect?) {
        helper.explain(text)
        let window = finder.settingsWindow()
        let origin = place(beside: window, setupFrame: setupFrame)
        shown = Shown(step: step, origin: origin, sawSettings: window != .closed)

        helper.show(at: origin) { [weak self] in
            self?.shown = nil
        }
    }

    // Closes the helper when `current` isn't its step or System Settings
    // has closed; otherwise moves it when its place changed. `setupFrame`
    // is the setup window's frame (AppKit space).
    func track(current: SetupStep, setupFrame: Rect?) {
        guard var state = shown else {
            return
        }

        guard current == state.step else {
            hide()
            return
        }

        let window = finder.settingsWindow()
        if window == .closed, state.sawSettings {
            hide()
            return
        }

        state.sawSettings = state.sawSettings || window != .closed
        let origin = place(beside: window, setupFrame: setupFrame)
        if origin != state.origin {
            helper.move(to: origin)
            state.origin = origin
        }

        shown = state
    }

    // Closes the helper, if it shows.
    func hide() {
        guard shown != nil else {
            return
        }

        shown = nil
        helper.close()
    }

    // The helper's origin beside System Settings' largest window (its
    // window-list bounds turned into AppKit space), else the setup window.
    private func place(beside window: SettingsWindow, setupFrame: Rect?) -> Point {
        let layout = helper.layout()
        let settings = window.bounds.map {
            HelperPlacement.appKitFrame($0, primaryHeight: layout.primaryHeight)
        }

        let anchor = HelperPlacement.anchor(settings: settings, setupWindow: setupFrame)
        return HelperPlacement.origin(size: helper.size, anchor: anchor, layout: layout)
    }
}

extension SettingsWindow {
    // The windows' bounds, in window-list space; none while closed.
    var bounds: [Rect] {
        switch self {
        case .closed:
            []
        case .open(let windows):
            windows
        }
    }
}
