import SashwireCore

/// The commands that start Sashwire.app, in the order to try them.
///
/// A CLI inside the app bundle opens that bundle first, so a copy of the
/// app outside /Applications starts too; every plan ends by opening the
/// app by bundle id. Each opens the app in the background (`-g`), so an
/// app started from the CLI never takes focus from the person at the Mac:
///
///     /Users/v/Applications/Sashwire.app/Contents/Helpers/sashwire
///       -> open -g /Users/v/Applications/Sashwire.app
///       -> open -g -b org.vinnyt.sashwire
public enum LaunchPlan {
    /// Where the CLI sits inside Sashwire.app.
    public static let helperSuffix = BundleLayout.helperPath

    private static let openTool = "/usr/bin/open"
    private static let backgroundFlag = "-g"
    private static let bundleIDFlag = "-b"
    private static let bundleExtension = ".app"

    /// The commands for a CLI whose executable, symlinks resolved, is
    /// `resolvedExecutable`.
    public static func commands(resolvedExecutable: String?) -> [[String]] {
        let byBundleID = [openTool, backgroundFlag, bundleIDFlag, CodeRequirements.appIdentifier]
        guard let bundle = appBundle(containing: resolvedExecutable) else {
            return [byBundleID]
        }

        return [[openTool, backgroundFlag, bundle], byBundleID]
    }

    // The app bundle the CLI at `executable` ships in: the path before
    // `helperSuffix`, when that ends in `.app`.
    private static func appBundle(containing executable: String?) -> String? {
        guard let executable, executable.hasSuffix(helperSuffix) else {
            return nil
        }

        let bundle = String(executable.dropLast(helperSuffix.count))
        guard bundle.hasSuffix(bundleExtension) else {
            return nil
        }

        return bundle
    }
}

/// Whether Sashwire.app was started.
public enum LaunchResult: Equatable, Sendable {
    /// A command to start it succeeded.
    case started

    /// Every command failed.
    case failed
}

/// Starts Sashwire.app by running `LaunchPlan`'s commands.
public struct AppStarter: Sendable {
    // The exit status of a command that succeeded.
    private static let successStatus: Int32 = 0

    private let runner: any CommandRunner

    /// A starter that runs commands with `runner`.
    public init(runner: any CommandRunner) {
        self.runner = runner
    }

    /// Runs the plan's commands in order until one exits 0. Opening an
    /// app that already runs succeeds too.
    public func start(resolvedExecutable: String?) async -> LaunchResult {
        for command in LaunchPlan.commands(resolvedExecutable: resolvedExecutable) {
            let status = await runner.run(command)
            guard status != Self.successStatus else {
                return .started
            }
        }

        return .failed
    }
}
