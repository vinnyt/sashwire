import SashwireAppCore
import Synchronization

/// A `WindowFrameReading` that answers from a script and records every
/// window ID it is asked about.
public final class FakeReader: WindowFrameReading {
    /// One scripted answer.
    public enum Answer: Sendable {
        /// The window is at this snapshot; nil means it is gone.
        case window(WindowSnapshot?)

        /// Reading the window fails with this error.
        case failure(CatalogError)

        /// The window is where this says when it is read; nil means it is
        /// gone.
        case reading(@Sendable () -> WindowSnapshot?)

        /// The reading task is cancelled during the read, as when the
        /// session stops capture meanwhile; then `answer` is given.
        indirect case cancelling(Answer)
    }

    // The answers not given yet, and the window IDs asked about.
    private struct Script {
        var answers: [Answer]
        var requested: [UInt32] = []
    }

    private let script: Mutex<Script>

    /// A reader that gives `answers` in order and then repeats the last
    /// one. With no answers, the window is always gone.
    public init(_ answers: [Answer]) {
        script = Mutex(Script(answers: answers))
    }

    /// The window IDs asked about, in order.
    public var requested: [UInt32] {
        script.withLock { $0.requested }
    }

    /// The next scripted answer for `windowID`.
    public func snapshot(windowID: UInt32) async throws(CatalogError) -> WindowSnapshot? {
        let answer = script.withLock { script in
            script.requested.append(windowID)
            return script.answers.count > 1 ? script.answers.removeFirst() : script.answers.first
        }

        return try Self.give(answer)
    }

    // The window `answer` describes, or its error. Nil (no answers) means
    // the window is gone.
    private static func give(_ answer: Answer?) throws(CatalogError) -> WindowSnapshot? {
        switch answer {
        case .window(let snapshot):
            return snapshot
        case .failure(let error):
            throw error
        case .reading(let read):
            return read()
        case .cancelling(let next):
            withUnsafeCurrentTask { $0?.cancel() }
            return try give(next)
        case nil:
            return nil
        }
    }
}
