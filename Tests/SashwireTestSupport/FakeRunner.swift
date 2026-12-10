import SashwireCLI
import Synchronization

/// A `CommandRunner` that runs nothing. It records each command and
/// answers with scripted exit statuses.
public final class FakeRunner: CommandRunner {
    /// The status of a command run after the script is used up: a
    /// failure, like `open` given an app it can't find.
    public static let unscriptedStatus: Int32 = 1

    private struct State {
        var statuses: [Int32]
        var commands: [[String]] = []
    }

    private let state: Mutex<State>

    /// A runner whose commands exit with `statuses`, in order.
    public init(_ statuses: [Int32]) {
        state = Mutex(State(statuses: statuses))
    }

    /// Every command run, in order.
    public var commands: [[String]] {
        state.withLock { $0.commands }
    }

    /// Records `command` and returns the next scripted status.
    public func run(_ command: [String]) async -> Int32 {
        state.withLock { state in
            state.commands.append(command)
            return state.statuses.isEmpty ? Self.unscriptedStatus : state.statuses.removeFirst()
        }
    }
}
