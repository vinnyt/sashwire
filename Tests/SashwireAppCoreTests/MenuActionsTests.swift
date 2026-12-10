import SashwireCore
import Testing

@testable import SashwireAppCore

// Each item as the menu draws it, in the states it can be in.
private let stopAllDisabled = MenuActionItem(
    action: .stopAllSharing, title: MenuActions.stopAllTitle, isEnabled: false, isChecked: false)
private let stopAllEnabled = MenuActionItem(
    action: .stopAllSharing, title: MenuActions.stopAllTitle, isEnabled: true, isChecked: false)
private let remoteViewingOn = MenuActionItem(
    action: .allowRemoteViewing, title: MenuActions.remoteViewingTitle, isEnabled: true,
    isChecked: true)
private let remoteViewingOff = MenuActionItem(
    action: .allowRemoteViewing, title: MenuActions.remoteViewingTitle, isEnabled: true,
    isChecked: false)
private let openAtLoginOn = MenuActionItem(
    action: .openAtLogin, title: MenuActions.openAtLoginTitle, isEnabled: true, isChecked: true)
private let openAtLoginOff = MenuActionItem(
    action: .openAtLogin, title: MenuActions.openAtLoginTitle, isEnabled: true, isChecked: false)
private let installTool = MenuActionItem(
    action: .installCommandLineTool, title: MenuActions.installToolTitle, isEnabled: true,
    isChecked: false)
private let checkForUpdatesOn = MenuActionItem(
    action: .checkForUpdates, title: MenuActions.checkForUpdatesTitle, isEnabled: true,
    isChecked: false)
private let checkForUpdatesOff = MenuActionItem(
    action: .checkForUpdates, title: MenuActions.checkForUpdatesTitle, isEnabled: false,
    isChecked: false)
private let about = MenuActionItem(
    action: .showAbout, title: MenuActions.aboutTitle, isEnabled: true, isChecked: false)

@Suite("Menu action items")
struct MenuActionsTests {
    @Test("the top item is About Sashwire…, always enabled")
    func top() {
        #expect(MenuActions.top == [about])
    }

    @Test(
        "the upper items are Stop all sharing, then Allow remote viewing",
        arguments: [
            (0, RemoteViewing.allowed, [stopAllDisabled, remoteViewingOn]),
            (0, .disallowed, [stopAllDisabled, remoteViewingOff]),
            (1, .allowed, [stopAllEnabled, remoteViewingOn]),
            (3, .disallowed, [stopAllEnabled, remoteViewingOff]),
        ]
    )
    func upper(shareCount: Int, remoteViewing: RemoteViewing, items: [MenuActionItem]) {
        let shown = MenuActions.upper(shareCount: shareCount, remoteViewing: remoteViewing)

        #expect(shown == items)
    }

    // Open at Login is always enabled: choosing it while macOS can't find
    // the item tries to register it, so the person is never left without
    // a way to turn it back on.
    @Test(
        "the lower items are Open at Login, Install Command-Line Tool…, then Check for Updates…",
        arguments: [
            (LoginItemStatus.enabled, [openAtLoginOn, installTool, checkForUpdatesOff]),
            (.disabled, [openAtLoginOff, installTool, checkForUpdatesOff]),
            (.requiresApproval, [openAtLoginOff, installTool, checkForUpdatesOff]),
            (.unavailable, [openAtLoginOff, installTool, checkForUpdatesOff]),
        ]
    )
    func lower(loginItem: LoginItemStatus, items: [MenuActionItem]) {
        let shown = MenuActions.lower(
            loginItem: loginItem, updates: .unavailable, waitingUpdate: nil)

        #expect(shown == items)
    }

    // A dev build has no feed, so its item stays disabled; so does a
    // release build's while Sparkle can't check (it is already busy).
    @Test(
        "Check for Updates… is last in the lower items, enabled only when updates are available",
        arguments: [
            (UpdatesAvailability.available, [openAtLoginOn, installTool, checkForUpdatesOn]),
            (.unavailable, [openAtLoginOn, installTool, checkForUpdatesOff]),
        ]
    )
    func updates(availability: UpdatesAvailability, items: [MenuActionItem]) {
        let shown = MenuActions.lower(
            loginItem: .enabled, updates: availability, waitingUpdate: nil)

        #expect(shown == items)
    }

    @Test("a waiting update is offered above Check for Updates…")
    func waitingUpdate() throws {
        let shown = MenuActions.lower(
            loginItem: .enabled, updates: .available, waitingUpdate: "0.2.1")

        let titles = [
            "Open at Login", "Install Command-Line Tool\u{2026}", "Install Update 0.2.1\u{2026}",
            "Check for Updates\u{2026}",
        ]
        #expect(shown.map(\.title) == titles)
        let item = try #require(shown.first { $0.action == .installUpdate })
        #expect(item.isEnabled)
        #expect(!item.isChecked)
    }

    // Choosing it shows Sparkle's window, which can't open while Sparkle
    // is busy, or in a dev build.
    @Test("a waiting update can't be chosen while updates are unavailable")
    func waitingUpdateUnavailable() throws {
        let shown = MenuActions.lower(
            loginItem: .enabled, updates: .unavailable, waitingUpdate: "0.2.1")

        let item = try #require(shown.first { $0.action == .installUpdate })
        #expect(!item.isEnabled)
    }

    @Test("the items' titles")
    func titles() {
        #expect(MenuActions.stopAllTitle == "Stop all sharing")
        #expect(MenuActions.remoteViewingTitle == "Allow remote viewing")
        #expect(MenuActions.openAtLoginTitle == "Open at Login")
        #expect(MenuActions.installToolTitle == "Install Command-Line Tool\u{2026}")
        #expect(MenuActions.checkForUpdatesTitle == "Check for Updates\u{2026}")
        #expect(MenuActions.installUpdateTitle("0.2.1") == "Install Update 0.2.1\u{2026}")
        #expect(MenuActions.aboutTitle == "About Sashwire\u{2026}")
    }
}
