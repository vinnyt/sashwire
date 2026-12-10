import AppKit
import SashwireAppCore

/// Shows Install Command-Line Tool…'s message in an `NSAlert`, in front.
/// A message with a copy line shows it, selectable, under the text, with
/// a Copy Line button beside OK that puts it on the general pasteboard.
@MainActor
public struct ToolInstallAlert: ToolInstallPresenting {
    /// An alert presenter for this app.
    public init() {}

    /// Activates Sashwire, shows `message` and waits until the person
    /// presses a button. OK is the default.
    public func show(_ message: ToolInstallMessage) {
        let alert = NSAlert()
        alert.messageText = message.title
        alert.informativeText = message.body
        alert.addButton(withTitle: ToolInstallText.okTitle)
        if let line = message.copyLine {
            alert.accessoryView = Self.lineField(line)
            alert.addButton(withTitle: ToolInstallText.copyLineTitle)
        }

        // A menu bar app isn't active when its menu item is chosen.
        NSApp.activate()
        let response = alert.runModal()
        guard let line = message.copyLine, response == .alertSecondButtonReturn else {
            return
        }

        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(line, forType: .string)
    }

    // `line` in a monospaced label the person can select and copy by hand.
    private static func lineField(_ line: String) -> NSTextField {
        let field = NSTextField(labelWithString: line)
        field.font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        field.isSelectable = true
        field.sizeToFit()
        return field
    }
}
