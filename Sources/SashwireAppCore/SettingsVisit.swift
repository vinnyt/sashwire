import SashwireCore

// One trip to System Settings for a setup step: opens the step's page,
// with the drag helper beside it for a permission, and keeps the setup
// window clear of the windows macOS shows meanwhile.
//
// From macOS 27.3 the Screen Recording page takes no drag, and lists only
// the apps that asked. So the trip there starts by asking. macOS shows its
// alert only the first time, and doesn't say whether it did:
//
//     ask ─→ alert shows ─→ its button opens the page ─→ helper
//        └─→ no alert in `alertLooks` looks ─→ page opens, with the helper
//
// There, a Sashwire that may control System Settings, as with full access,
// can also find its own row in the list, so the helper comes with a ring
// around it.
@MainActor
final class SettingsVisit {
    // What a request to macOS waits for.
    private enum Request {
        // Nothing: macOS wasn't asked, or it was dealt with.
        case idle

        // Its alert, which `looks` looks haven't found.
        case alert(looks: Int)

        // System Settings, which the alert's button opens. Deny opens
        // nothing.
        case settings
    }

    // How many looks find no alert before there is none: it takes macOS a
    // moment to show one.
    private static let alertLooks = 3

    private let dependencies: SetupDependencies
    private let tracker: HelperTracker
    private let pointer: RowPointer
    private var request = Request.idle

    // The step the trip is for; nil while there is no trip.
    private var step: SetupStep?

    // The windows the setup window last kept clear of, in AppKit space.
    // It moves only when these change, so it stays where the person then
    // puts it.
    private var cleared: [Rect] = []

    init(dependencies: SetupDependencies) {
        self.dependencies = dependencies
        let helper = dependencies.helper
        tracker = HelperTracker(helper: helper, finder: dependencies.settingsWindows)
        pointer = RowPointer(pointing: dependencies.pointing, layout: { helper.layout() })
    }

    // Starts the trip to `pane` for `step`.
    func start(_ pane: SettingsPane, for step: SetupStep) {
        self.step = step
        cleared = []
        pointer.stop()
        guard pane == .screenRecording, !control.takesDrag else {
            request = .idle
            open(pane)
            return
        }

        request = .alert(looks: 0)
        dependencies.asking.askForScreenRecording()
    }

    // Goes on with the trip while `current` is its step, else ends it.
    func follow(current: SetupStep) {
        guard current == step else {
            end()
            return
        }

        let alerts = dependencies.settingsWindows.permissionAlerts()
        let settings = dependencies.settingsWindows.settingsWindow().bounds
        advance(alerts: alerts, settings: settings)
        tracker.track(current: current, setupFrame: dependencies.window.frame)
        keepClear(of: alerts + settings)
    }

    // Ends the trip, if there is one, and closes the helper and the ring.
    func end() {
        step = nil
        request = .idle
        tracker.hide()
        pointer.stop()
    }

    private var control: ControlPermission {
        dependencies.host.controlPermission
    }

    private func advance(alerts: [Rect], settings: [Rect]) {
        switch request {
        case .idle:
            break
        case .alert(let looks):
            guard alerts.isEmpty else {
                request = .settings
                return
            }

            guard looks + 1 == Self.alertLooks else {
                request = .alert(looks: looks + 1)
                return
            }

            request = .idle
            open(.screenRecording)
        case .settings:
            guard alerts.isEmpty, !settings.isEmpty else {
                return
            }

            request = .idle
            showHelper(for: .screenRecording)
        }
    }

    private func open(_ pane: SettingsPane) {
        dependencies.settings.open(pane)
        if let kind = pane.permission {
            showHelper(for: kind)
        }
    }

    private func showHelper(for kind: PermissionKind) {
        tracker.show(
            for: kind.step, text: HelperText(for: kind, control: control),
            setupFrame: dependencies.window.frame)
        let mayPoint =
            dependencies.permissions.control(of: SettingsWindow.appBundleID) == .granted
        if kind == .screenRecording, !control.takesDrag, mayPoint {
            pointer.start()
        }
    }

    // Moves the setup window off `windows` (window-list space) and the
    // helper, if they cover it.
    private func keepClear(of windows: [Rect]) {
        let layout = dependencies.helper.layout()
        let frames = windows.map {
            HelperPlacement.appKitFrame($0, primaryHeight: layout.primaryHeight)
        }
        guard frames != cleared, let window = dependencies.window.frame else {
            return
        }

        cleared = frames
        let others = frames + [tracker.frame].compactMap(\.self)
        let origin = HelperPlacement.clearOrigin(of: window, avoiding: others, layout: layout)
        if let origin {
            dependencies.window.move(to: origin)
        }
    }
}
