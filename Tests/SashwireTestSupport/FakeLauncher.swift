import Foundation
import SashwireAppCore

/// An `AppLaunching` that records what it was asked to open and answers
/// as a test says. Nothing runs.
public final class FakeLauncher: AppLaunching {
    /// How every `open` ends.
    public enum Answer: Sendable {
        /// The app started as process `pid`.
        case started(pid: Int32)

        /// The app couldn't be started: `open` throws `LaunchFailure`.
        case fails

        /// `open` never returns and ignores cancellation, like an open
        /// waiting at a prompt on the Mac that no one answers.
        case hangs
    }

    private let answer: Answer
    private let urls = WaitableList<URL>()

    // Holds `.hangs` opens. Nothing releases it, and a held task that is
    // cancelled keeps waiting.
    private let hold = Gate(.held, onCancel: .keepsWaiting)

    /// A launcher whose every `open` ends as `answer` says.
    public init(_ answer: Answer) {
        self.answer = answer
    }

    /// Every URL `open` was given, in order, including ones that failed
    /// or hang.
    public var opened: [URL] {
        urls.elements
    }

    /// Returns once `open` was called `count` times, or the task is
    /// cancelled.
    public func waitForOpens(_ count: Int) async {
        await urls.wait(forCount: count)
    }

    /// Records `url`, then answers.
    public func open(_ url: URL) async throws(LaunchFailure) -> Int32 {
        urls.append(url)
        switch answer {
        case .started(let pid):
            return pid
        case .fails:
            throw LaunchFailure()
        case .hangs:
            await hold.pass()
            // Not reached: nothing releases `hold`.
            throw LaunchFailure()
        }
    }
}
