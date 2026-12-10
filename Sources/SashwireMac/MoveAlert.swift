import AppKit
import SashwireAppCore

/// Asks, in an `NSAlert` brought in front of other apps' windows, to move
/// Sashwire to Applications; opens a folder in Finder; quits.
@MainActor
public struct MoveAlert: MovePrompting {
    // Escape presses Quit: AppKit gives it only to a button named Cancel.
    private static let escape = "\u{1b}"

    /// An alert presenter for this app.
    public init() {}

    /// Activates Sashwire and shows `MoveText`'s alert until the person
    /// presses a button. Return presses Open Applications Folder, Escape
    /// presses Quit.
    public func askToMove() -> MoveChoice {
        let alert = NSAlert()
        alert.messageText = MoveText.title
        alert.informativeText = MoveText.body
        alert.addButton(withTitle: MoveText.openFolderTitle)
        alert.addButton(withTitle: MoveText.quitTitle).keyEquivalent = Self.escape

        // A menu bar app opened from Finder may not be frontmost, and the
        // alert would sit behind Finder's window. Not `activate()`: since
        // macOS 14 it only activates when the active app yields, which
        // another app never does for us (as in `SparkleUpdates`).
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else {
            return .quit
        }

        return .openApplicationsFolder
    }

    /// Opens the folder at `path` in Finder.
    public func openFolder(_ path: String) {
        NSWorkspace.shared.open(URL(fileURLWithPath: path, isDirectory: true))
    }

    /// Quits Sashwire.app the normal way.
    public func quit() {
        NSApp.terminate(nil)
    }
}
