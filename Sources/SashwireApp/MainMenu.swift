import AppKit

// Sashwire.app's main menu. A menu bar app never shows it, but AppKit
// still looks up its key equivalents while Sashwire is active, so in the
// setup window ⌘C copies the selected text, ⌘A selects it all, ⌘W
// closes the window (as its close button does) and ⌘Q quits. Each item
// goes to the first responder chain, so it acts only where it applies.
@MainActor
enum MainMenu {
    private static let quitTitle = "Quit Sashwire"
    private static let editTitle = "Edit"
    private static let copyTitle = "Copy"
    private static let selectAllTitle = "Select All"
    private static let windowTitle = "Window"
    private static let closeTitle = "Close Window"

    // Command is a key equivalent's default modifier.
    private static let quitKey = "q"
    private static let copyKey = "c"
    private static let selectAllKey = "a"
    private static let closeKey = "w"

    // The application menu, then Edit and Window.
    static func make() -> NSMenu {
        let application = NSMenu()
        application.addItem(
            withTitle: quitTitle, action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: quitKey)

        let edit = NSMenu(title: editTitle)
        edit.addItem(
            withTitle: copyTitle, action: #selector(NSText.copy(_:)), keyEquivalent: copyKey)
        edit.addItem(
            withTitle: selectAllTitle, action: #selector(NSText.selectAll(_:)),
            keyEquivalent: selectAllKey)

        let window = NSMenu(title: windowTitle)
        window.addItem(
            withTitle: closeTitle, action: #selector(NSWindow.performClose(_:)),
            keyEquivalent: closeKey)

        let main = NSMenu()
        for submenu in [application, edit, window] {
            let item = NSMenuItem()
            item.submenu = submenu
            main.addItem(item)
        }
        return main
    }
}
