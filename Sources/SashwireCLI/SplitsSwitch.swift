/// Whether a run has splits: with `.on`, the pane keys after the prefix
/// act (`PrefixKeys`). Every release build is `.off`, so its runs are
/// 1.1's; a debug build reads its value from the environment
/// (`Sources/sashwire/main.swift`), and the rest of the CLI sees only the
/// run's `CLIEnvironment`. The switch goes once splits are finished.
public enum SplitsSwitch: Equatable, Sendable {
    /// No pane keys: prefix `|`, `-`, `o`, `x` and the arrows do nothing.
    case off

    /// The pane keys act.
    case on

    /// The switch a debug build's environment value sets: `.on` only for
    /// exactly `1`, `.off` for anything else, none included.
    public init(devValue: String?) {
        self = devValue == "1" ? .on : .off
    }
}
