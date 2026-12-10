import SashwireAppCore

/// A `MovePrompting` that records what it was asked to do, in order, and
/// answers the alert as a test says. Nothing is shown, opened or quit.
@MainActor
public final class FakeMovePrompt: MovePrompting {
    /// One thing the prompt was asked to do.
    public enum Call: Equatable, Sendable {
        /// Showed the alert asking to move Sashwire.
        case asked

        /// Opened the folder at this path in Finder.
        case opened(String)

        /// Quit Sashwire.
        case quit
    }

    /// Everything asked of the prompt, in order.
    public private(set) var calls: [Call] = []

    private let choice: MoveChoice

    /// A prompt whose alert is always answered with `choice`.
    public init(_ choice: MoveChoice = .quit) {
        self.choice = choice
    }

    /// Records the alert, and answers with the choice given at init.
    public func askToMove() -> MoveChoice {
        calls.append(.asked)
        return choice
    }

    /// Records the folder.
    public func openFolder(_ path: String) {
        calls.append(.opened(path))
    }

    /// Records the quit.
    public func quit() {
        calls.append(.quit)
    }
}
