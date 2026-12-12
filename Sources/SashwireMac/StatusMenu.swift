import AppKit
import SashwireAppCore
import SashwireCore

/// Sashwire.app's menu bar item and its menu, drawn from `MenuText`.
///
/// The menu starts with `MenuActions`' top item, "About Sashwire…", and a
/// separator. Then come the status lines, a socket problem if there is
/// one and one line per share; every line above the next separator is
/// disabled: it only informs. Below that separator come `MenuActions`'
/// upper items, the permissions line, which opens setup when `MenuText`
/// says it does, "Set Up Sashwire…", the lower items and "Quit Sashwire". The
/// permissions, the remote viewing switch, the login item, whether
/// updates are available and the update waiting are read again each time
/// the menu opens, since each can change while the app runs.
@MainActor
public final class StatusMenu: NSObject, NSMenuDelegate {
    private static let accessibilityTitle = "Sashwire"
    private static let quitTitle = "Quit Sashwire"
    private static let quitKey = "q"

    // Status lines sit flush; share lines one level in, under them.
    private static let statusIndentation = 0
    private static let shareIndentation = 1

    private let permissions: any PermissionReading
    private let input: InputSupport
    private let remoteViewing: @MainActor () -> RemoteViewing
    private let loginItem: @MainActor () -> LoginItemStatus
    private let updates: @MainActor () -> UpdatesAvailability
    private let waitingUpdate: @MainActor () -> String?
    private let onSetUp: @MainActor () -> Void
    private let onOpen: @MainActor () -> Void
    private let onAction: @MainActor (MenuAction) -> Void
    private let menu = NSMenu()
    private var statusItem: NSStatusItem?
    private var shares: [Share] = []
    private var socketLine: String?

    /// A menu that reads the permissions from `permissions` and shows the
    /// Input mark as `input` says. It reads the switch with
    /// `remoteViewing`, the login item's status with `loginItem`, whether
    /// updates are available with `updates` and the version of the update
    /// waiting, if any, with `waitingUpdate`.
    /// Choosing "Set Up Sashwire…", or a permissions line with a ✗, runs
    /// `onSetUp`; choosing an action item runs `onAction` with its action;
    /// opening the menu runs `onOpen` first.
    public init(
        permissions: any PermissionReading,
        input: InputSupport,
        remoteViewing: @escaping @MainActor () -> RemoteViewing,
        loginItem: @escaping @MainActor () -> LoginItemStatus,
        updates: @escaping @MainActor () -> UpdatesAvailability,
        waitingUpdate: @escaping @MainActor () -> String?,
        onSetUp: @escaping @MainActor () -> Void,
        onOpen: @escaping @MainActor () -> Void,
        onAction: @escaping @MainActor (MenuAction) -> Void
    ) {
        self.permissions = permissions
        self.input = input
        self.remoteViewing = remoteViewing
        self.loginItem = loginItem
        self.updates = updates
        self.waitingUpdate = waitingUpdate
        self.onSetUp = onSetUp
        self.onOpen = onOpen
        self.onAction = onAction
        super.init()
        menu.delegate = self
        menu.autoenablesItems = false
    }

    /// Puts the item in the menu bar, as `MenuBarItem` makes it: named at
    /// once, its place left to macOS.
    public func install() {
        let item = MenuBarItem.make(on: SystemStatusBar()).item
        item.menu = menu
        statusItem = item
        redraw()
    }

    /// Shows `shares`, in order.
    public func show(shares: [Share]) {
        self.shares = shares
        redraw()
    }

    /// Shows `line`, one of `MenuText`'s socket lines, under the status
    /// lines.
    public func showSocketLine(_ line: String) {
        socketLine = line
        redraw()
    }

    /// Runs `onOpen`, then redraws with the permissions, the switch, the
    /// login item, the updates and the update waiting as they are now, as
    /// the menu opens.
    public func menuNeedsUpdate(_ menu: NSMenu) {
        onOpen()
        redraw()
    }

    // Draws the symbol and every line from the current state.
    private func redraw() {
        let symbol = MenuText.symbolName(shareCount: shares.count)
        statusItem?.button?.image = NSImage(
            systemSymbolName: symbol, accessibilityDescription: Self.accessibilityTitle)

        menu.removeAllItems()
        for item in MenuActions.top {
            menu.addItem(actionItem(item))
        }
        menu.addItem(.separator())
        var lines = MenuText.statusLines(shareCount: shares.count)
        if let socketLine {
            lines.append(socketLine)
        }
        for line in lines {
            menu.addItem(Self.infoItem(line, indentation: Self.statusIndentation))
        }
        for share in shares {
            menu.addItem(
                Self.infoItem(MenuText.shareLine(share), indentation: Self.shareIndentation))
        }
        menu.addItem(.separator())
        let upper = MenuActions.upper(shareCount: shares.count, remoteViewing: remoteViewing())
        for item in upper {
            menu.addItem(actionItem(item))
        }
        menu.addItem(permissionsItem())
        menu.addItem(setUpItem(MenuText.setUpTitle))
        let lower = MenuActions.lower(
            loginItem: loginItem(), updates: updates(), waitingUpdate: waitingUpdate())
        for item in lower {
            menu.addItem(actionItem(item))
        }
        menu.addItem(Self.quitItem())
    }

    // An action item as `MenuActions` draws it; choosing it runs
    // `onAction` with the action it carries.
    private func actionItem(_ item: MenuActionItem) -> NSMenuItem {
        let menuItem = NSMenuItem(title: item.title, action: #selector(act(_:)), keyEquivalent: "")
        menuItem.target = self
        menuItem.representedObject = item.action
        menuItem.isEnabled = item.isEnabled
        menuItem.state = item.isChecked ? .on : .off
        return menuItem
    }

    // The person chose an action item.
    @objc private func act(_ sender: NSMenuItem) {
        guard let action = sender.representedObject as? MenuAction else {
            return
        }

        onAction(action)
    }

    // The permissions line as `MenuText` draws it: disabled when it only
    // informs, opening setup when a mark is ✗.
    private func permissionsItem() -> NSMenuItem {
        let line = MenuText.permissionsLine(
            screenRecording: permissions.screenRecording(),
            accessibility: permissions.accessibility(),
            input: input)
        switch line.role {
        case .inform:
            return Self.infoItem(line.title, indentation: Self.statusIndentation)
        case .opensSetup:
            return setUpItem(line.title)
        }
    }

    // An enabled line that opens setup.
    private func setUpItem(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(setUp(_:)), keyEquivalent: "")
        item.target = self
        return item
    }

    // The person chose a line that opens setup.
    @objc private func setUp(_ sender: NSMenuItem) {
        onSetUp()
    }

    // A disabled line of text.
    private static func infoItem(_ title: String, indentation: Int) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        item.indentationLevel = indentation
        return item
    }

    // ⌘Q: a key equivalent's default modifier is Command. The action goes
    // to the application, whose delegate decides how to quit.
    private static func quitItem() -> NSMenuItem {
        NSMenuItem(
            title: quitTitle,
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: quitKey)
    }
}
