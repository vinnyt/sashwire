import SashwireCore

// A request refused, with the reply that says why.
struct Refusal: Error {
    let reply: ErrorReply
}

// The error replies Sashwire.app sends a CLI, and how failures map to
// them. Every message is fixed text and numbers, except the launch
// refusals that name the app: that name comes from the app's bundle, so
// the whole message goes through `WireLimits.clampedForWire`.
enum SessionReplies {
    // Sashwire's setup at the Mac isn't finished: Screen Recording or
    // Accessibility is missing, or ScreenCaptureKit refused for want of
    // Screen Recording. Nothing is served until both are granted
    // (`SetupGate`). It names the menu item, which is always there, not
    // the setup window, which the person may have closed. Its code is the
    // one the CLI acts on as a missing permission.
    static let setupNeeded = ErrorReply(
        code: .permissionMissing,
        message: "Sashwire isn't set up on this Mac yet. Finish setup at the Mac first "
            + "(Sashwire menu › " + MenuText.setUpTitle + "), then try again.")

    static let remoteViewingOff = ErrorReply(
        code: .notAllowed, message: "Remote viewing is turned off in Sashwire's menu on the Mac.")

    // The person chose which apps Sashwire may control, and `name` isn't
    // one of them. Its window goes on being shown.
    static func viewOnly(_ name: String) -> ErrorReply {
        ErrorReply(
            code: .viewOnly,
            message: WireLimits.clampedForWire(
                "View only: allow \(name) in Sashwire's setup on the Mac to type here."))
    }

    // The person chose which apps Sashwire may control, which leaves out
    // the process that runs every app's Open and Save panels. The window
    // goes on being shown.
    static let panelViewOnly = ErrorReply(
        code: .viewOnly,
        message: "Open and Save panels need full access. Turn it on in Sashwire's setup.")

    // The person at the Mac stopped every share from the menu. It ends
    // what is shown, without refusing: the CLI can pick again.
    static let stoppedAtMac = ErrorReply(
        code: .internal, message: "Sharing was stopped at the Mac.")

    static let emptyPane = ErrorReply(code: .malformed, message: "The pane has no pixels.")

    static let unsupported = ErrorReply(
        code: .unsupported, message: "This version of Sashwire.app can't do that yet.")

    static let listFailed = ErrorReply(
        code: .internal, message: "Sashwire.app couldn't list the windows on screen.")

    static let captureFailed = ErrorReply(
        code: .internal, message: "Sashwire.app couldn't capture the window.")

    static let windowClosed = ErrorReply(code: .noSuchWindow, message: "The window was closed.")

    static let leftDisplay = ErrorReply(
        code: .internal, message: "The window moved to another display.")

    static let leftScreen = ErrorReply(
        code: .internal, message: "The window went to the Dock or another Space.")

    static let captureStopped = ErrorReply(
        code: .internal, message: "Capture stopped unexpectedly.")

    // A window off screen didn't come onto the Mac's screen in time, or a
    // step of bringing it there failed. What was changed was sent back.
    static let notBroughtHere = ErrorReply(
        code: .internal, message: "The window didn't come onto the Mac's screen.")

    // A show of a window that isn't on the Mac's screen didn't say the
    // person agreed to bring it here, so nothing changed. Picking it again
    // in the CLI asks first.
    static let notAgreed = ErrorReply(
        code: .internal,
        message: "The window isn't on the Mac's screen. Pick it again to bring it here.")

    // A launch named no listable bundle in the app's own scan.
    static let noSuchApp = ErrorReply(
        code: .noSuchApp, message: "No app with that identifier is installed.")

    // A launch came while another was waiting for its app's window.
    static let launchBusy = ErrorReply(
        code: .internal, message: "Sashwire.app is already starting an app.")

    // The app `name` couldn't be opened.
    static func couldNotStart(_ name: String) -> ErrorReply {
        ErrorReply(
            code: .internal,
            message: WireLimits.clampedForWire("Sashwire.app couldn't start \(name)."))
    }

    // The app `name` started, but no window of it could be shown before
    // the launch's wait ended.
    static func noWindowYet(_ name: String) -> ErrorReply {
        ErrorReply(
            code: .internal,
            message: WireLimits.clampedForWire("\(name) started but has no window yet."))
    }

    // No listable window `windowID` is on screen.
    static func noSuchWindow(_ windowID: UInt32) -> ErrorReply {
        ErrorReply(code: .noSuchWindow, message: "No window with id \(windowID) is on screen.")
    }

    // The peer failed a check; the message says which, never with the
    // peer's own strings.
    static func denied(_ denial: PeerDenial) -> ErrorReply {
        ErrorReply(code: .notAllowed, message: denial.message)
    }

    // Listing the windows failed.
    static func listing(_ error: CatalogError) -> ErrorReply {
        switch error {
        case .permissionMissing: setupNeeded
        case .failed: listFailed
        }
    }

    // Reading where the window to show is failed.
    static func placing(_ error: CatalogError) -> ErrorReply {
        switch error {
        case .permissionMissing: setupNeeded
        case .failed: captureFailed
        }
    }

    // Starting the capture of window `windowID` failed.
    static func starting(_ error: CaptureError, windowID: UInt32) -> ErrorReply {
        switch error {
        case .permissionMissing: setupNeeded
        case .noSuchWindow: noSuchWindow(windowID)
        case .failed: captureFailed
        }
    }

    // A capture ended on its own.
    static func ended(_ end: CaptureEnd) -> ErrorReply {
        switch end {
        case .windowClosed: windowClosed
        case .leftDisplay: leftDisplay
        case .leftScreen: leftScreen
        case .failed: captureStopped
        }
    }

    // Every share was stopped from outside its session.
    static func stopped(_ reason: StopReason) -> ErrorReply {
        switch reason {
        case .stoppedAtMac: stoppedAtMac
        case .remoteViewingOff: remoteViewingOff
        }
    }
}
