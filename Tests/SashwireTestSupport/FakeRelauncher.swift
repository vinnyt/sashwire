import SashwireAppCore

/// An `AppRelaunching` that records what it would spawn and how often it
/// would quit. Nothing runs.
@MainActor
public final class FakeRelauncher: AppRelaunching {
    /// How `spawn` ends.
    public enum Mode: Sendable {
        /// The command starts.
        case succeeds

        /// The command can't start: `spawn` throws `Failure`.
        case fails
    }

    /// The error a `.fails` relauncher throws.
    public struct Failure: Error {}

    /// Every command `spawn` was given, including ones that failed.
    public private(set) var spawned: [[String]] = []

    /// How many times `quit()` was called.
    public private(set) var quitCount = 0

    /// Runs inside each `quit()`, as AppKit closing the setup window while
    /// Sashwire terminates would; nil runs nothing.
    public var onQuit: (@MainActor () -> Void)?

    private let mode: Mode

    /// A relauncher whose spawns end as `mode` says.
    public init(_ mode: Mode = .succeeds) {
        self.mode = mode
    }

    /// Records `command`, then throws `Failure` if the mode says so.
    public func spawn(_ command: [String]) throws {
        spawned.append(command)
        if mode == .fails {
            throw Failure()
        }
    }

    /// Counts the call, then runs `onQuit`.
    public func quit() {
        quitCount += 1
        onQuit?()
    }
}
