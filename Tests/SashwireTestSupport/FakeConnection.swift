import SashwireAppCore
import SashwireCore
import Synchronization

/// A `Connection` whose peer follows a script. It records every message
/// sent and every close, and lets a test add messages, hang up, hold
/// frames at a gate and make sends fail.
public final class FakeConnection: Connection {
    /// The error a failing send throws, like `EPIPE` once the peer is gone.
    public struct Failure: Error, Equatable {
        /// The failure.
        public init() {}
    }

    /// One thing the peer does.
    public enum Incoming: Sendable {
        /// The peer sends this message.
        case message(Message)

        /// Reading fails with this error.
        case failure(any Error)
    }

    /// What the peer does once the script is used up.
    public enum Ending: Sendable {
        /// Closes its end: `receive()` returns nil.
        case hangsUp

        /// Stays connected: `receive()` waits for `push(_:)`, `hangUp()` or
        /// `close()`.
        case staysOpen
    }

    /// How a waiting `receive()` treats cancellation of its task.
    public enum Waiting: Sendable {
        /// It returns nil.
        case cancellable

        /// It keeps waiting, like a blocking socket read: only `push(_:)`,
        /// `hangUp()` and `close()` end it.
        case ignoresCancellation
    }

    /// Which sends fail. Once one has failed, every later send fails too:
    /// the peer is gone.
    public enum Sending: Sendable {
        /// None fail.
        case succeeds

        /// Every frame fails.
        case failsFrames

        /// The first `count` sends succeed; the rest fail.
        case failsAfter(Int)

        /// The first `count` sends go through; later ones wait until
        /// `releaseSends()` or `close()`, like writes to a peer that has
        /// stopped reading. Once the connection is closed, they fail.
        case heldAfter(Int)
    }

    // What a `receive()` does next.
    private enum Step {
        case deliver(Incoming)
        case end
        case wait(AsyncStream<Void>)
    }

    private struct State {
        var script: [Incoming]
        var ending: Ending
        var isClosed = false
        var hasFailed = false
        var sentCount = 0
        var attemptCount = 0
        var receiveCount = 0

        // Wakes the waiting `receive()`.
        var receiver: AsyncStream<Void>.Continuation?
    }

    private let waiting: Waiting
    private let sending: Sending
    private let state: Mutex<State>
    private let frameGate: Gate
    // Holds `.heldAfter` sends. A held send whose task is cancelled goes
    // on, so a test past its time limit ends rather than hangs.
    private let sendGate = Gate(.held)
    // Holds `waitForHangUp()` until the peer hangs up or the connection
    // is closed; cancelling a waiting task doesn't end it.
    private let hangUpGate: Gate
    private let attempts = WaitableList<Message>()
    private let deliveries = WaitableList<Message>()
    private let closes = WaitableList<Void>()
    private let receives = WaitableList<Void>()

    /// A connection whose peer does `script`, then `ending`. With `frames`
    /// held, frame sends wait until `releaseFrames()` or `close()`, and a
    /// held send whose task is cancelled does as `heldFrames` says.
    public init(
        _ script: [Incoming],
        then ending: Ending = .hangsUp,
        waiting: Waiting = .cancellable,
        sending: Sending = .succeeds,
        frames: Gate.Mode = .open,
        heldFrames: Gate.OnCancel = .passes
    ) {
        self.waiting = waiting
        self.sending = sending
        state = Mutex(State(script: script, ending: ending))
        frameGate = Gate(frames, onCancel: heldFrames)
        hangUpGate = Gate(ending == .hangsUp ? .open : .held, onCancel: .keepsWaiting)
    }

    /// The messages sent successfully, in order.
    public var sent: [Message] {
        deliveries.elements
    }

    /// Every message a send was started for, including ones still waiting
    /// at the gate and ones that failed.
    public var attempted: [Message] {
        attempts.elements
    }

    /// How many times `close()` was called.
    public var closeCount: Int {
        closes.elements.count
    }

    /// How many times `receive()` was called.
    public var receiveCount: Int {
        state.withLock { $0.receiveCount }
    }

    /// The peer sends `message` after the rest of the script.
    public func push(_ message: Message) {
        let receiver = state.withLock { state in
            state.script.append(.message(message))
            return Self.takeReceiver(&state)
        }
        receiver?.finish()
    }

    /// Reading fails with `error` after the rest of the script.
    public func pushFailure(_ error: any Error) {
        let receiver = state.withLock { state in
            state.script.append(.failure(error))
            return Self.takeReceiver(&state)
        }
        receiver?.finish()
    }

    /// The peer closes its end once the script is used up: a waiting
    /// `waitForHangUp()` returns.
    public func hangUp() {
        let receiver = state.withLock { state in
            state.ending = .hangsUp
            return Self.takeReceiver(&state)
        }
        receiver?.finish()
        hangUpGate.release()
    }

    /// Lets held frames, and every later frame, go out.
    public func releaseFrames() {
        frameGate.release()
    }

    /// Lets sends held by `.heldAfter`, and every later send, go out.
    public func releaseSends() {
        sendGate.release()
    }

    /// Returns once `isReady` holds for the messages sent, or the task is
    /// cancelled.
    public func waitForSent(until isReady: @escaping @Sendable ([Message]) -> Bool) async {
        await deliveries.wait(until: isReady)
    }

    /// Returns once `isReady` holds for the messages attempted, or the
    /// task is cancelled.
    public func waitForAttempted(until isReady: @escaping @Sendable ([Message]) -> Bool) async {
        await attempts.wait(until: isReady)
    }

    /// Returns once `receive()` has been called `count` times, or the task
    /// is cancelled.
    public func waitForReceives(_ count: Int) async {
        await receives.wait(forCount: count)
    }

    /// Returns once the connection was closed, or the task is cancelled.
    public func waitForClose() async {
        await closes.wait(forCount: 1)
    }

    /// Records `message`, waits at the gate if it is a frame or `sending`
    /// holds it, then sends it or throws `Failure` as `sending` says.
    /// Throws `Failure` once the connection is closed.
    public func send(_ message: Message) async throws {
        attempts.append(message)
        let attempt = state.withLock { state in
            state.attemptCount += 1
            return state.attemptCount
        }
        if case .frame = message {
            await frameGate.pass()
        }
        if case .heldAfter(let count) = sending, attempt > count {
            await sendGate.pass()
        }

        let failed = state.withLock { state in
            if state.isClosed || failsFirst(message, after: state.sentCount) {
                state.hasFailed = true
            }
            if !state.hasFailed {
                state.sentCount += 1
            }
            return state.hasFailed
        }
        guard !failed else {
            throw Failure()
        }

        deliveries.append(message)
    }

    /// The next scripted message or error; nil once the peer hung up or
    /// the connection was closed. With the script used up and the peer
    /// still connected, waits as `waiting` says.
    public func receive() async throws -> Message? {
        state.withLock { $0.receiveCount += 1 }
        receives.append(())
        while true {
            switch nextStep() {
            case .deliver(.message(let message)):
                return message
            case .deliver(.failure(let error)):
                throw error
            case .end:
                return nil
            case .wait(let wake):
                guard await waitForPeer(wake) == .woken else {
                    return nil
                }
            }
        }
    }

    /// Returns at once if the peer hung up or the connection is closed;
    /// otherwise when `hangUp()` or `close()` is called. Reads nothing.
    public func waitForHangUp() async {
        await hangUpGate.pass()
    }

    /// Closes the connection: a waiting `receive()` or `waitForHangUp()`
    /// returns, and held and later sends fail.
    public func close() async {
        let receiver = state.withLock { state in
            state.isClosed = true
            return Self.takeReceiver(&state)
        }
        receiver?.finish()
        frameGate.release()
        sendGate.release()
        hangUpGate.release()
        closes.append(())
    }

    // Whether `message`, sent after `count` successful sends, is the
    // first to fail.
    private func failsFirst(_ message: Message, after count: Int) -> Bool {
        switch (sending, message) {
        case (.succeeds, _), (.heldAfter, _):
            false
        case (.failsFrames, .frame):
            true
        case (.failsFrames, _):
            false
        case (.failsAfter(let limit), _):
            count >= limit
        }
    }

    private func nextStep() -> Step {
        state.withLock { state in
            guard !state.isClosed else {
                return .end
            }

            guard state.script.isEmpty else {
                return .deliver(state.script.removeFirst())
            }

            guard state.ending == .staysOpen else {
                return .end
            }

            let (wake, continuation) = AsyncStream<Void>.makeStream()
            state.receiver = continuation
            return .wait(wake)
        }
    }

    // How waiting for the peer ended.
    private enum WaitEnd {
        case woken
        case cancelled
    }

    private func waitForPeer(_ wake: AsyncStream<Void>) async -> WaitEnd {
        switch waiting {
        case .cancellable:
            for await _ in wake {}
            return Task.isCancelled ? .cancelled : .woken
        case .ignoresCancellation:
            // An unstructured task doesn't inherit cancellation, so only a
            // wake ends this wait.
            await Task { for await _ in wake {} }.value
            return .woken
        }
    }

    private static func takeReceiver(_ state: inout State) -> AsyncStream<Void>.Continuation? {
        defer { state.receiver = nil }
        return state.receiver
    }
}
