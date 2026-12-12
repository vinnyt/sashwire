import SashwireAppCore
import Synchronization

/// A `CaptureService` that records every capture it starts and hands out
/// `FakeStream`s, or fails to start.
public final class FakeCapture: CaptureService {
    /// One capture started.
    public struct Start: Sendable {
        /// The window captured.
        public let windowID: UInt32

        /// How it was first captured.
        public let config: CaptureConfig

        /// Where its frames go: a test delivers frames and ends the capture
        /// through it.
        public let sink: FrameSink

        /// The capture's stream.
        public let stream: FakeStream
    }

    private let startFailure: CaptureError?
    private let applyFailure: CaptureError?
    private let applyMode: Gate.Mode
    private let startGate: Gate
    private let starts = WaitableList<Start>()

    /// A service whose starts fail with `startFailure`, if given, and whose
    /// streams fail to apply with `applyFailure`, if given. With `starts`
    /// held, each start waits until `releaseStarts()`, or a
    /// `releaseOneStart()` for it, before it answers, even if its task is
    /// cancelled, as a real start would. Each stream's
    /// applies wait at its `applyGate`, in `applies` mode.
    public init(
        startFailure: CaptureError? = nil,
        applyFailure: CaptureError? = nil,
        starts: Gate.Mode = .open,
        applies: Gate.Mode = .open
    ) {
        self.startFailure = startFailure
        self.applyFailure = applyFailure
        applyMode = applies
        startGate = Gate(starts, onCancel: .keepsWaiting)
    }

    /// The captures started, in order. A failed start isn't one.
    public var started: [Start] {
        starts.elements
    }

    /// Returns once `count` starts were asked for, held or not, or the task
    /// is cancelled.
    public func waitForStartRequests(_ count: Int) async {
        await startGate.waitForArrivals(count)
    }

    /// Lets held starts, and every later one, answer.
    public func releaseStarts() {
        startGate.release()
    }

    /// Lets one held start answer while the rest stay held: the oldest one
    /// waiting, else the next to be asked for.
    public func releaseOneStart() {
        startGate.releaseOne()
    }

    /// Waits at the gate, then starts a capture or throws the scripted
    /// error.
    public func start(windowID: UInt32, config: CaptureConfig, sink: FrameSink)
        async throws(CaptureError) -> any CaptureStream
    {
        await startGate.pass()
        if let startFailure {
            throw startFailure
        }

        let stream = FakeStream(applyFailure: applyFailure, applies: applyMode)
        starts.append(Start(windowID: windowID, config: config, sink: sink, stream: stream))
        return stream
    }
}

/// A `CaptureStream` that records the configurations applied and the
/// stops.
public final class FakeStream: CaptureStream {
    /// The gate every apply passes, once recorded, before it answers.
    public let applyGate: Gate

    /// The gate every stop passes, once recorded, before it returns.
    public let stopGate: Gate

    private let applyFailure: CaptureError?
    private let applies = WaitableList<CaptureConfig>()
    private let stops = WaitableList<Void>()
    private let stopAction = Mutex<(@Sendable () -> Void)?>(nil)

    /// A stream whose applies wait at a gate in `applies` mode, then fail
    /// with `applyFailure`, if given, and whose stops wait at one in
    /// `stops` mode.
    public init(
        applyFailure: CaptureError? = nil, applies: Gate.Mode = .open, stops: Gate.Mode = .open
    ) {
        self.applyFailure = applyFailure
        applyGate = Gate(applies)
        stopGate = Gate(stops)
    }

    /// Every configuration asked for, including ones that failed.
    public var applied: [CaptureConfig] {
        applies.elements
    }

    /// How many times `stop()` was called.
    public var stopCount: Int {
        stops.elements.count
    }

    /// Returns once `count` configurations were asked for, or the task is
    /// cancelled.
    public func waitForApplies(_ count: Int) async {
        await applies.wait(forCount: count)
    }

    /// Records `config`, waits at `applyGate`, then throws the scripted
    /// error, if any.
    public func apply(_ config: CaptureConfig) async throws(CaptureError) {
        applies.append(config)
        await applyGate.pass()
        if let applyFailure {
            throw applyFailure
        }
    }

    /// Has every later `stop()` call `action` first, so a test can see
    /// what had happened by the time the capture stopped.
    public func onStop(_ action: @escaping @Sendable () -> Void) {
        stopAction.withLock { $0 = action }
    }

    /// Calls the action given to `onStop(_:)`, if any, records the stop,
    /// then waits at `stopGate`.
    public func stop() async {
        stopAction.withLock { $0 }?()
        stops.append(())
        await stopGate.pass()
    }
}
