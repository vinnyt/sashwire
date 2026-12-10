import Foundation
import SashwireAppCore

/// Runs an AppleScript in Sashwire's own process with `NSAppleScript`, on
/// the main thread. Its `do shell script … with administrator privileges`
/// shows macOS's password prompt and blocks until the command ends.
@MainActor
public struct AppleScriptRunner: PrivilegedRunning {
    // The error number AppleScript reports when the person cancels the
    // prompt (`userCanceledErr`).
    private static let userCancelled = -128

    /// A runner in this process.
    public init() {}

    /// Compiles and runs `appleScript`. A cancelled prompt reads as
    /// cancelled; any other error, a script that won't compile included,
    /// as failed. The error's text is dropped: it can name the helper's
    /// path.
    public func run(appleScript: String) -> ToolInstallOutcome {
        guard let script = NSAppleScript(source: appleScript) else {
            return .failed
        }

        var error: NSDictionary?
        script.executeAndReturnError(&error)
        guard let error else {
            return .installed
        }

        let number = error[NSAppleScript.errorNumber] as? Int
        return number == Self.userCancelled ? .cancelled : .failed
    }
}
