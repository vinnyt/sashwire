import Foundation
import Testing

@testable import SashwirePOSIX

// The longest a child process waits for its signal's event, as a failure
// limit only: SIGALRM then ends it.
private let childEventLimitSeconds: UInt32 = 10

// Serialized: dispositions are per process, and these tests change
// SIGWINCH's. In this process they raise only SIGWINCH, never a signal
// that ends a process; a hang-up is raised only in a child process.
@Suite("Signal watcher", .serialized, .timeLimit(.minutes(1)))
struct SignalWatcherTests {
    @Test(
        "signals map to the events they stand for",
        arguments: [
            (SIGWINCH, SignalEvent.windowChanged),
            (SIGHUP, .terminate(SIGHUP)),
            (SIGINT, .terminate(SIGINT)),
            (SIGTERM, .terminate(SIGTERM)),
            (SIGUSR1, nil),
            (SIGPIPE, nil),
            (SIGKILL, nil),
        ] as [(Int32, SignalEvent?)]
    )
    func signalMapping(signal: Int32, expected: SignalEvent?) {
        #expect(SignalEvent(signal: signal) == expected)
    }

    @Test("by default the hang-up, interrupt, terminate and window-change signals are watched")
    func watchesTerminalSignalsByDefault() {
        #expect(Set(SignalWatcher.defaultSignals) == [SIGHUP, SIGINT, SIGTERM, SIGWINCH])
    }

    @Test("watching a signal that stands for no event is a programming error")
    func unmappedSignalIsRefused() async {
        await #expect(processExitsWith: .failure) {
            _ = SignalWatcher.start([SIGUSR1])
        }
    }

    @Test("a window change arrives as an event")
    func deliversWindowChange() async throws {
        let watcher = SignalWatcher.start([SIGWINCH])
        defer { watcher.stop() }

        try #require(kill(getpid(), SIGWINCH) == 0)

        var events = watcher.events.makeAsyncIterator()
        #expect(await events.next() == .windowChanged)
    }

    @Test("a hang-up becomes an event instead of ending the process")
    func hangUpBecomesEvent() async {
        await #expect(processExitsWith: .success) {
            alarm(childEventLimitSeconds)
            let watcher = SignalWatcher.start([SIGHUP])
            guard kill(getpid(), SIGHUP) == 0 else {
                exit(EXIT_FAILURE)
            }

            var events = watcher.events.makeAsyncIterator()
            guard await events.next() == .terminate(SIGHUP) else {
                exit(EXIT_FAILURE)
            }
            watcher.stop()
        }
    }

    @Test("a watched signal is ignored while watching, so its default action never runs")
    func watchingIgnoresSignal() throws {
        let watcher = SignalWatcher.start([SIGWINCH])
        defer { watcher.stop() }

        #expect(try SignalDisposition(of: SIGWINCH).handler == SignalDisposition.ignored)
    }

    @Test("stop puts back exactly the disposition watching replaced")
    func stopRestoresDisposition() throws {
        let original = try replaceDisposition(of: SIGWINCH, with: markedDefaultDisposition())
        defer { restoreDisposition(of: SIGWINCH, to: original) }
        let watcher = SignalWatcher.start([SIGWINCH])

        watcher.stop()

        let marked = SignalDisposition(markedDefaultDisposition())
        #expect(try SignalDisposition(of: SIGWINCH) == marked)
    }

    @Test("signals that aren't watched keep their dispositions")
    func watchesOnlyGivenSignals() throws {
        let others = [SIGHUP, SIGINT, SIGTERM]
        let before = try others.map { try SignalDisposition(of: $0) }

        let watcher = SignalWatcher.start([SIGWINCH])
        defer { watcher.stop() }

        #expect(try others.map { try SignalDisposition(of: $0) } == before)
    }

    @Test("stop finishes the events")
    func stopFinishesEvents() async {
        let watcher = SignalWatcher.start([SIGWINCH])

        watcher.stop()

        #expect(await collect(watcher.events).isEmpty)
    }

    @Test("stopping a second time changes nothing")
    func stopTwiceIsHarmless() throws {
        let watcher = SignalWatcher.start([SIGWINCH])
        watcher.stop()
        let original = try replaceDisposition(of: SIGWINCH, with: markedDefaultDisposition())
        defer { restoreDisposition(of: SIGWINCH, to: original) }

        watcher.stop()

        let marked = SignalDisposition(markedDefaultDisposition())
        #expect(try SignalDisposition(of: SIGWINCH) == marked)
    }

    @Test("releasing a watcher stops it")
    func releaseStops() throws {
        let original = try replaceDisposition(of: SIGWINCH, with: markedDefaultDisposition())
        defer { restoreDisposition(of: SIGWINCH, to: original) }

        _ = SignalWatcher.start([SIGWINCH])

        let marked = SignalDisposition(markedDefaultDisposition())
        #expect(try SignalDisposition(of: SIGWINCH) == marked)
    }

    @Test("without a kernel queue nothing changes and the events end at once")
    func noQueueChangesNothing() async throws {
        let before = try SignalDisposition(of: SIGWINCH)

        let watcher = SignalWatcher.start([SIGWINCH]) { () throws(SystemError) -> Int32 in
            throw SystemError(call: "kqueue", code: EMFILE)
        }
        defer { watcher.stop() }

        #expect(try SignalDisposition(of: SIGWINCH) == before)
        #expect(await collect(watcher.events).isEmpty)
    }

    @Test("a queue that refuses the signals is closed, nothing changes and the events end")
    func refusedQueueIsClosed() async throws {
        let (readEnd, writeEnd) = try makePipe()
        defer { close(writeEnd) }
        let before = try SignalDisposition(of: SIGWINCH)

        // A pipe stands in for the kernel queue: registering on it fails.
        let watcher = SignalWatcher.start([SIGWINCH]) { readEnd }
        defer { watcher.stop() }

        try await waitForNoReader(on: writeEnd)
        #expect(try SignalDisposition(of: SIGWINCH) == before)
        #expect(await collect(watcher.events).isEmpty)
    }

    @Test("a wait refused with EBADF ends the events and leaves the descriptor alone")
    func failedWaitEndsEvents() async throws {
        let (readEnd, writeEnd) = try makePipe()
        defer {
            close(readEnd)
            close(writeEnd)
        }
        let (events, continuation) = AsyncStream.makeStream(of: SignalEvent.self)
        let kernelQueue = SignalWatcher.KernelQueue(readEnd)

        // A pipe stands in for the kernel queue, which someone else closed.
        SignalWatcher.deliver(from: kernelQueue, to: continuation) { _ throws(SystemError) in
            throw SystemError(call: "kevent", code: EBADF)
        }

        #expect(await collect(events).isEmpty)
        #expect(fcntl(readEnd, F_GETFD) != -1)
        kernelQueue.withOpen { _ in Issue.record("a queue someone else closed was used") }
    }

    @Test("a wait that fails otherwise closes the queue and ends the events")
    func failedWaitClosesQueue() async throws {
        let (readEnd, writeEnd) = try makePipe()
        defer { close(writeEnd) }
        let (events, continuation) = AsyncStream.makeStream(of: SignalEvent.self)
        let kernelQueue = SignalWatcher.KernelQueue(readEnd)

        // A pipe stands in for the kernel queue: its end closing shows.
        SignalWatcher.deliver(from: kernelQueue, to: continuation) { _ throws(SystemError) in
            throw SystemError(call: "kevent", code: EINVAL)
        }

        #expect(await collect(events).isEmpty)
        try await waitForNoReader(on: writeEnd)
        kernelQueue.withOpen { _ in Issue.record("a closed queue was used") }
    }

    @Test("stop after a failed wait puts back the disposition and wakes no other queue")
    func stopAfterFailedWait() async throws {
        let original = try replaceDisposition(of: SIGWINCH, with: markedDefaultDisposition())
        defer { restoreDisposition(of: SIGWINCH, to: original) }
        let watcher = SignalWatcher.start(
            [SIGWINCH],
            makeQueue: { () throws(SystemError) in try SystemCall.check(kqueue(), "kqueue") },
            wait: { _ throws(SystemError) in throw SystemError(call: "kevent", code: EINVAL) }
        )
        // The events end once the reader has closed the queue.
        #expect(await collect(watcher.events).isEmpty)

        // A new queue likely takes the closed one's number. stop() must not
        // trigger the user event it registers, as it would the old queue's.
        let other = try makeQueueWithStopEvent()
        defer { close(other) }
        watcher.stop()

        #expect(pendingEvents(on: other) == 0)
        let marked = SignalDisposition(markedDefaultDisposition())
        #expect(try SignalDisposition(of: SIGWINCH) == marked)
    }

    // A new kernel queue with a user event registered under the watcher's
    // stop identifier. The caller closes it.
    private func makeQueueWithStopEvent() throws -> Int32 {
        let queue = kqueue()
        try #require(queue != -1)
        var event = kevent(
            ident: 0,
            filter: Int16(EVFILT_USER),
            flags: UInt16(EV_ADD | EV_CLEAR),
            fflags: 0,
            data: 0,
            udata: nil
        )
        try #require(kevent(queue, &event, 1, nil, 0, nil) == 0)
        return queue
    }

    // How many events `queue` has ready now, without waiting.
    private func pendingEvents(on queue: Int32) -> Int32 {
        var event = kevent()
        var noWait = timespec(tv_sec: 0, tv_nsec: 0)
        return kevent(queue, nil, 0, &event, 1, &noWait)
    }

    // Every event until `events` finishes.
    private func collect(_ events: AsyncStream<SignalEvent>) async -> [SignalEvent] {
        var received: [SignalEvent] = []
        for await event in events {
            received.append(event)
        }
        return received
    }
}
