import AppKit
import Foundation
import SashwireAppCore
import Sparkle

/// Sashwire.app's self-updates, through Sparkle's standard updater: it
/// checks the feed and asks at the Mac, in Sparkle's window, before it
/// installs. `UpdatePrompts` decides whether a check shows that window,
/// and keeps the update found waiting in the menu; `UpdateWindowWait`
/// holds a scheduled update's window back until nobody is typing. Each
/// install and relaunch goes to `UpdateInstaller`, which lets it go ahead
/// only while no CLI is connected, after stopping the server.
///
/// Only a build whose Info.plist has `SUFeedURL` updates itself: the
/// release script adds it, `build_app.py` doesn't. Any other build never
/// creates or starts an updater, and "Check for Updates…" stays disabled.
///
/// Sparkle's controller, updater and delegate calls are main-thread only;
/// so is this.
@MainActor
public final class SparkleUpdates: NSObject, SPUUpdaterDelegate, BackgroundUpdateChecking {
    // The Info.plist key that names the feed.
    private static let feedKey = "SUFeedURL"

    // The error that holds a background check back, which Sparkle ends
    // quietly: nothing was shown yet.
    private static let heldBackDomain = "org.vinnyt.sashwire.updates"
    private static let heldBackCode = 1
    private static let heldBackDescription =
        "The update was put off with Remind Me Later, less than a day ago."

    private let installer: UpdateInstaller
    private let prompts: UpdatePrompts
    private let wait: UpdateWindowWait

    // Made only when the build has a feed; started by `start()`.
    private var controller: SPUStandardUpdaterController?

    /// Updates whose installs and relaunches `installer` decides on, whose
    /// window `prompts` decides on, and whose scheduled window `wait`
    /// holds back until nobody is typing.
    public init(installer: UpdateInstaller, prompts: UpdatePrompts, wait: UpdateWindowWait) {
        self.installer = installer
        self.prompts = prompts
        self.wait = wait
        super.init()
        guard Self.hasFeed() else {
            return
        }

        controller = SPUStandardUpdaterController(
            startingUpdater: false, updaterDelegate: self, userDriverDelegate: self)
    }

    /// Whether "Check for Updates…" can be chosen now: only in a build
    /// with a feed, once started, and while Sparkle isn't busy with an
    /// update (its own menu validation reads `canCheckForUpdates` too).
    public var isAvailable: Bool {
        controller?.updater.canCheckForUpdates ?? false
    }

    /// Starts the updater, which then checks the feed on its schedule.
    /// Does nothing in a build with no feed, or once started.
    public func start() {
        controller?.startUpdater()
    }

    /// Checks the feed now, in Sparkle's own window. Does nothing in a
    /// build with no feed.
    public func checkForUpdates() {
        controller?.checkForUpdates(nil)
    }

    /// Checks the feed in the background, as Sparkle's own schedule does: a
    /// new version shows Sparkle's window unless Remind Me Later holds it
    /// back. Does nothing in a build with no feed, or while an update
    /// session is in progress (Sparkle would only log that it ignored the
    /// call).
    public func checkInBackground() {
        guard let updater = controller?.updater, !updater.sessionInProgress else {
            return
        }

        updater.checkForUpdatesInBackground()
    }

    /// Sparkle found `updateItem`, which now waits in the menu. A check
    /// from the menu always goes on to Sparkle's window. A background
    /// check is held back, by throwing, while Remind Me Later keeps that
    /// version quiet; Sparkle then ends it without showing anything.
    public func updater(
        _ updater: SPUUpdater, shouldProceedWithUpdate updateItem: SUAppcastItem,
        updateCheck: SPUUpdateCheck
    ) throws {
        // The same field as in `updater(_:userDidMake:forUpdate:state:)`:
        // `UpdatePrompts` compares versions as text.
        let version = updateItem.displayVersionString
        prompts.found(version)
        let check: UpdateCheckKind =
            updateCheck == .updatesInBackground ? .background : .fromMenu
        if prompts.shouldShow(version, check: check) {
            return
        }

        // Held back: the person sees nothing, but Sparkle logs this as an
        // error, about once every 5 minutes during the quiet period.
        throw NSError(
            domain: Self.heldBackDomain, code: Self.heldBackCode,
            userInfo: [NSLocalizedDescriptionKey: Self.heldBackDescription])
    }

    /// The person chose Install Update, Remind Me Later or Skip This
    /// Version in Sparkle's window for `updateItem`.
    public func updater(
        _ updater: SPUUpdater, userDidMake choice: SPUUserUpdateChoice,
        forUpdate updateItem: SUAppcastItem, state: SPUUserUpdateState
    ) {
        guard let choice = Self.updateChoice(choice) else {
            return
        }

        prompts.chose(choice, version: updateItem.displayVersionString)
    }

    /// Sparkle's check found no update: nothing waits in the menu.
    public func updaterDidNotFindUpdate(_ updater: SPUUpdater) {
        prompts.noneFound()
    }

    /// The person cancelled the download of the update they chose to
    /// install: it counts as Remind Me Later.
    public func userDidCancelDownload(_ updater: SPUUpdater) {
        prompts.cancelledDownload()
    }

    /// Sparkle downloaded an update in the background and would install it
    /// when the app quits. Sashwire takes it over: `immediateInstallHandler`
    /// installs and relaunches, and runs once no CLI is connected.
    public func updater(
        _ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
        immediateInstallationBlock immediateInstallHandler: @escaping () -> Void
    ) -> Bool {
        installer.installWhenIdle(immediateInstallHandler)
        return true
    }

    /// Sparkle is about to install and relaunch, for an update the person
    /// chose to install or one `updater(_:willInstallUpdateOnQuit:…)` let
    /// go. While a CLI is connected, `installHandler` waits until none is.
    public func updater(
        _ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem,
        untilInvokingBlock installHandler: @escaping () -> Void
    ) -> Bool {
        installer.shouldPostpone(installHandler)
    }

    /// Sparkle's update ended with an error, its check found nothing, or
    /// `updater(_:shouldProceedWithUpdate:updateCheck:)` held a background
    /// check back.
    public func updater(_ updater: SPUUpdater, didAbortWithError error: any Error) {
        installer.updateAborted()
    }

    // Sparkle's choice as `UpdatePrompts` takes it; nil for a choice a
    // later Sparkle adds.
    private static func updateChoice(_ choice: SPUUserUpdateChoice) -> UpdateChoice? {
        switch choice {
        case .install:
            return .install
        case .dismiss:
            return .later
        case .skip:
            return .skip
        @unknown default:
            return nil
        }
    }

    // Whether the running bundle's Info.plist names a feed.
    private static func hasFeed() -> Bool {
        guard let feed = Bundle.main.object(forInfoDictionaryKey: feedKey) as? String else {
            return false
        }

        return !feed.isEmpty
    }
}

// Sparkle's gentle reminders: its standard window shows a scheduled update
// in front once nobody is typing (`UpdateWindowWait`); until then
// Sashwire waits, and the menu offers the update.
extension SparkleUpdates: @MainActor SPUStandardUserDriverDelegate {
    /// True: Sashwire decides when a scheduled update comes forward, so
    /// Sparkle needn't warn that a menu bar app's update window may go
    /// unseen.
    public var supportsGentleScheduledUpdateReminders: Bool {
        true
    }

    /// Whether Sparkle shows a scheduled update now: only after
    /// `UpdateWindowWait.idleThreshold` without input, and never for a
    /// version Remind Me Later holds back (as in a resumed session, which
    /// skips `updater(_:shouldProceedWithUpdate:updateCheck:)`). Otherwise
    /// Sashwire shows it later.
    public func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool
    ) -> Bool {
        wait.showsNow(update.displayVersionString)
    }

    /// Before a scheduled update shows: if Sparkle shows it now, Sashwire
    /// activates so the window opens in front of other apps' windows.
    /// Otherwise Sashwire waits until nobody is typing, then asks Sparkle
    /// to show it in focus, as "Check for Updates…" does. Sparkle brings
    /// a check from the menu forward itself.
    public func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState
    ) {
        guard !state.userInitiated else {
            return
        }

        let version = update.displayVersionString
        guard handleShowingUpdate else {
            wait.start(version) { [weak self] in
                self?.checkForUpdates()
            }
            return
        }

        // Never in front for a version Remind Me Later holds back.
        guard prompts.shouldShow(version, check: .background) else {
            return
        }

        // Not `activate()`: since macOS 14 it only activates when the
        // active app yields, which another app never does for us. Sparkle
        // makes the same choice for its own activations. Once the SDK gives
        // this a real deprecation version, the build fails (warnings are
        // errors); then use whatever Sparkle uses instead.
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    /// The person gave the update window attention, or chose in it: the
    /// wait is over.
    public func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        wait.stop()
    }

    /// Sparkle's update session is ending: nothing is left to bring
    /// forward.
    public func standardUserDriverWillFinishUpdateSession() {
        wait.stop()
    }
}
