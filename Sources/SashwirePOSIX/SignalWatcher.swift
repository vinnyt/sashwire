import Foundation
import Synchronization

/// What a signal asks a terminal program to do.
public enum SignalEvent: Equatable, Sendable {
    /// Clean up and exit: the signal, such as `SIGHUP` when the SSH
    /// connection drops, asks the program to end.
    case terminate(Int32)

    /// The terminal's size changed (`SIGWINCH`).
    case windowChanged

    /// The event `signal` stands for: `.windowChanged` for `SIGWINCH`,
    /// `.terminate` for `SIGHUP`, `SIGINT` and `SIGTERM`, nil for any other.
    public init?(signal: Int32) {
        switch signal {
        case SIGWINCH:
            self = .windowChanged
        case SIGHUP, SIGINT, SIGTERM:
            self = .terminate(signal)
        default:
            return nil
        }
    }
}

/// Turns signals into events a task can await.
///
/// While watching, each watched signal is ignored, so its default action
/// (such as ending the process) never runs and it interrupts no system
/// call; a kernel queue still records it. `stop()` puts back the
/// dispositions watching replaced. Releasing the watcher stops it too. A child
/// started while watching inherits the ignored signals, so start children
/// before or after.
///
/// Signals that arrive faster than they are read come as one event. Watch
/// each signal with one watcher at a time, and iterate `events` from one
/// task.
public final class SignalWatcher: Sendable {
    /// The signals a terminal program watches: hang-up, interrupt,
    /// terminate and window change.
    public static let defaultSignals: [Int32] = [SIGHUP, SIGINT, SIGTERM, SIGWINCH]

    /// One event per signal received. Finishes when `stop()` is called, or
    /// at once when the kernel can't watch signals (no descriptors left),
    /// in which case no disposition was changed. Also finishes if waiting
    /// for signals fails; the signals stay ignored until `stop()`.
    public let events: AsyncStream<SignalEvent>

    // A disposition watching replaced.
    private struct Replaced {
        let signal: Int32
        let action: sigaction
    }

    // What `stop()` undoes: the kernel queue, which the reader closes once
    // `stop()` wakes it, and the dispositions to put back.
    private struct Watch {
        let kernelQueue: KernelQueue
        let replaced: [Replaced]
    }

    // The kernel queue's descriptor, shared by the reader, which alone
    // closes it, and `stop()`, which wakes the reader through it. Both
    // happen under the lock, so `stop()` never touches the number once it
    // is closed and may be another descriptor's.
    final class KernelQueue: Sendable {
        // The descriptor the reader waits on.
        let descriptor: Int32

        private let isOpen = Mutex(true)

        init(_ descriptor: Int32) {
            self.descriptor = descriptor
        }

        // Runs `body` with the descriptor, unless it's closed.
        func withOpen(_ body: (Int32) -> Void) {
            isOpen.withLock { open in
                if open {
                    body(descriptor)
                }
            }
        }

        // Closes the descriptor, unless it's closed already.
        func close() {
            isOpen.withLock { open in
                guard open else {
                    return
                }

                open = false
                // Nothing can be done if closing fails: it's released anyway.
                _ = Darwin.close(descriptor)
            }
        }

        // Treats the descriptor as closed without closing it: someone else
        // did, so the number is no longer ours.
        func forget() {
            isOpen.withLock { $0 = false }
        }
    }

    // The identifier of the user event `stop()` triggers to wake the reader.
    private static let stopIdentifier: UInt = 0

    private let continuation: AsyncStream<SignalEvent>.Continuation
    private let watch: Mutex<Watch?>

    private init(
        events: AsyncStream<SignalEvent>,
        continuation: AsyncStream<SignalEvent>.Continuation,
        watch: Watch?
    ) {
        self.events = events
        self.continuation = continuation
        self.watch = Mutex(watch)
    }

    deinit {
        stop()
    }

    /// Starts watching `signals`, each of which must stand for a
    /// `SignalEvent`.
    public static func start(_ signals: [Int32] = defaultSignals) -> SignalWatcher {
        start(signals) { () throws(SystemError) in
            try SystemCall.check(kqueue(), "kqueue")
        }
    }

    // `start(_:)`, with `makeQueue` making the kernel queue so tests can
    // make it fail.
    static func start(
        _ signals: [Int32],
        makeQueue: () throws(SystemError) -> Int32
    ) -> SignalWatcher {
        start(signals, makeQueue: makeQueue, wait: nextSignal(on:))
    }

    // `start(_:makeQueue:)`, with `wait` waiting for the queue's next
    // signal so tests can make it fail.
    static func start(
        _ signals: [Int32],
        makeQueue: () throws(SystemError) -> Int32,
        wait: @escaping @Sendable (Int32) throws(SystemError) -> Int32?
    ) -> SignalWatcher {
        precondition(
            signals.allSatisfy { SignalEvent(signal: $0) != nil },
            "every watched signal must stand for an event"
        )
        let (events, continuation) = AsyncStream.makeStream(of: SignalEvent.self)
        let watch: Watch
        do throws(SystemError) {
            watch = try begin(signals, makeQueue: makeQueue)
        } catch {
            continuation.finish()
            return SignalWatcher(events: events, continuation: continuation, watch: nil)
        }

        let kernelQueue = watch.kernelQueue
        DispatchQueue(label: "org.vinnyt.sashwire.signals").async {
            deliver(from: kernelQueue, to: continuation, waitingWith: wait)
        }
        return SignalWatcher(events: events, continuation: continuation, watch: watch)
    }

    /// Stops watching: puts back each signal's earlier disposition and
    /// finishes `events`. Stopping again does nothing.
    public func stop() {
        guard let watch = watch.withLock({ $0.take() }) else {
            return
        }

        Self.putBack(watch.replaced)
        continuation.finish()
        watch.kernelQueue.withOpen(Self.wake)
    }

    // Yields an event for each signal `wait` reads from `kernelQueue`
    // until `stop()` wakes it, then closes it; finishes `continuation`
    // either way. A wait that fails closes the queue too, unless it failed
    // with EBADF: then someone else closed it.
    static func deliver(
        from kernelQueue: KernelQueue,
        to continuation: AsyncStream<SignalEvent>.Continuation,
        waitingWith wait: (Int32) throws(SystemError) -> Int32?
    ) {
        defer { continuation.finish() }
        while true {
            let signal: Int32?
            do throws(SystemError) {
                signal = try wait(kernelQueue.descriptor)
            } catch {
                if error.code == EBADF {
                    kernelQueue.forget()
                } else {
                    kernelQueue.close()
                }
                return
            }

            guard let signal else {
                kernelQueue.close()
                return
            }

            if let event = SignalEvent(signal: signal) {
                continuation.yield(event)
            }
        }
    }

    // A new kernel queue recording `signals`, which are then ignored. On
    // failure, undoes what it did and throws.
    private static func begin(
        _ signals: [Int32],
        makeQueue: () throws(SystemError) -> Int32
    ) throws(SystemError) -> Watch {
        let kernelQueue = try makeQueue()
        var replaced: [Replaced] = []
        do throws(SystemError) {
            try register(signals, on: kernelQueue)
            for signal in signals {
                replaced.append(try ignore(signal))
            }
        } catch {
            putBack(replaced)
            _ = Darwin.close(kernelQueue)
            throw error
        }
        return Watch(kernelQueue: KernelQueue(kernelQueue), replaced: replaced)
    }

    // Has `kernelQueue` record each of `signals`, and the stop event.
    private static func register(
        _ signals: [Int32],
        on kernelQueue: Int32
    ) throws(SystemError) {
        let stopEvent = kevent(
            ident: stopIdentifier,
            filter: Int16(EVFILT_USER),
            flags: UInt16(EV_ADD | EV_CLEAR),
            fflags: 0,
            data: 0,
            udata: nil
        )
        let signalEvents = signals.map { signal in
            kevent(
                ident: UInt(signal),
                filter: Int16(EVFILT_SIGNAL),
                flags: UInt16(EV_ADD),
                fflags: 0,
                data: 0,
                udata: nil
            )
        }
        let changes = [stopEvent] + signalEvents
        _ = try SystemCall.check(
            kevent(kernelQueue, changes, Int32(changes.count), nil, 0, nil),
            "kevent"
        )
    }

    // Ignores `signal`, returning the disposition it replaced.
    private static func ignore(_ signal: Int32) throws(SystemError) -> Replaced {
        var ignoring = sigaction()
        ignoring.__sigaction_u.__sa_handler = SIG_IGN
        var previous = sigaction()
        _ = try SystemCall.check(sigaction(signal, &ignoring, &previous), "sigaction")
        return Replaced(signal: signal, action: previous)
    }

    // Puts back `replaced`, last first, so a signal listed twice ends with
    // the disposition it had before watching.
    private static func putBack(_ replaced: [Replaced]) {
        for entry in replaced.reversed() {
            var action = entry.action
            // Can't fail: the kernel took this signal's disposition before.
            _ = sigaction(entry.signal, &action, nil)
        }
    }

    // Triggers the stop event, so the reader returns and closes the queue.
    private static func wake(_ kernelQueue: Int32) {
        var trigger = kevent(
            ident: stopIdentifier,
            filter: Int16(EVFILT_USER),
            flags: 0,
            fflags: UInt32(NOTE_TRIGGER),
            data: 0,
            udata: nil
        )
        // Can't fail: the queue stays open, with the stop event registered,
        // until the reader sees it.
        _ = kevent(kernelQueue, &trigger, 1, nil, 0, nil)
    }

    // The next signal `kernelQueue` records, or nil once the stop event
    // fires.
    private static func nextSignal(on kernelQueue: Int32) throws(SystemError) -> Int32? {
        var event = kevent()
        _ = try SystemCall.retrying("kevent") {
            Int(kevent(kernelQueue, nil, 0, &event, 1, nil))
        }
        guard event.filter == Int16(EVFILT_SIGNAL) else {
            return nil
        }

        return Int32(event.ident)
    }
}
