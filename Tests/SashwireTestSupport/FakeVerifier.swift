import SashwireAppCore
import SashwireCore

/// A `PeerVerifier` that gives fixed facts, or fails to gather any.
public struct FakeVerifier: PeerVerifier {
    /// The error a failing verifier throws.
    public struct Failure: Error {}

    /// What the verifier answers.
    public enum Answer: Sendable {
        /// These facts.
        case facts(PeerFacts)

        /// The facts couldn't be gathered: `facts()` throws `Failure`.
        case failure
    }

    private let answer: Answer

    /// A verifier that answers `answer`.
    public init(_ answer: Answer) {
        self.answer = answer
    }

    /// The scripted facts, or `Failure`.
    public func facts() async throws -> PeerFacts {
        switch answer {
        case .facts(let facts):
            return facts
        case .failure:
            throw Failure()
        }
    }
}
