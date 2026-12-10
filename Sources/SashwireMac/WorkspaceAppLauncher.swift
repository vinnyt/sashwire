import AppKit
import SashwireAppCore

/// Starts apps through `NSWorkspace`.
public struct WorkspaceAppLauncher: AppLaunching {
    /// A launcher that asks `NSWorkspace` each time.
    public init() {}

    /// Opens the bundle at `url`, activating the app, and gives its process
    /// ID. Any error from `NSWorkspace` is a `LaunchFailure`.
    public func open(_ url: URL) async throws(LaunchFailure) -> Int32 {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        do {
            let app = try await NSWorkspace.shared.openApplication(
                at: url, configuration: configuration)
            return app.processIdentifier
        } catch {
            throw LaunchFailure()
        }
    }
}
