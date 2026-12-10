import SashwireAppCore
import Synchronization

/// A `SocketBinder` that answers from a script: a listener, or a failure
/// to bind. Binds can be held, like a slow bind, to act while one runs.
public final class FakeBinder: SocketBinder {
    /// One scripted answer.
    public typealias Answer = Result<any Listener, SocketBindError>

    private let answers: Mutex<[Answer]>
    private let calls = Mutex(0)
    private let gate: Gate

    /// A binder that gives `answers` in order and then repeats the last.
    /// With `binds` held, each bind waits until `releaseBinds()`, even if
    /// its task is cancelled, as a real bind would.
    public init(answers: [Answer], binds: Gate.Mode = .open) {
        precondition(!answers.isEmpty, "a binder needs an answer")
        self.answers = Mutex(answers)
        gate = Gate(binds, onCancel: .keepsWaiting)
    }

    /// A binder that claims the socket with `listener`.
    public convenience init(_ listener: any Listener, binds: Gate.Mode = .open) {
        self.init(answers: [.success(listener)], binds: binds)
    }

    /// A binder that fails with `failure`.
    public convenience init(failure: SocketBindError) {
        self.init(answers: [.failure(failure)])
    }

    /// How many times `bind()` was called.
    public var bindCount: Int {
        calls.withLock { $0 }
    }

    /// Lets held binds, and every later one, answer.
    public func releaseBinds() {
        gate.release()
    }

    /// Returns once `count` binds were asked for, held or not, or the task
    /// is cancelled.
    public func waitForBindRequests(_ count: Int) async {
        await gate.waitForArrivals(count)
    }

    /// Returns once `count` held binds had their task cancelled, or the
    /// task is cancelled.
    public func waitForCancelledBinds(_ count: Int) async {
        await gate.waitForCancellations(count)
    }

    /// Waits at the gate, then gives the next answer.
    public func bind() async throws(SocketBindError) -> any Listener {
        calls.withLock { $0 += 1 }
        await gate.pass()
        let answer = answers.withLock { answers in
            answers.count > 1 ? answers.removeFirst() : answers[0]
        }
        return try answer.get()
    }
}
