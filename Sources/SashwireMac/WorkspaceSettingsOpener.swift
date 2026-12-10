import AppKit
import SashwireAppCore

/// Opens System Settings' pages through `NSWorkspace`.
public struct WorkspaceSettingsOpener: SettingsOpening {
    /// An opener that asks `NSWorkspace` each time.
    public init() {}

    /// Opens `pane.address`. The addresses are fixed and always parse.
    public func open(_ pane: SettingsPane) {
        guard let url = URL(string: pane.address) else {
            return
        }

        NSWorkspace.shared.open(url)
    }
}
