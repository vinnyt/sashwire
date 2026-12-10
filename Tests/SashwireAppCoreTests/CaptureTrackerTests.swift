import Foundation
import SashwireAppCore
import SashwireCore
import SashwireTestSupport
import Synchronization
import Testing

@Suite("Capture tracker", .timeLimit(.minutes(1)))
struct CaptureTrackerTests {
    typealias Fixtures = AppCoreFixtures

    private static let pane = PixelSize(width: 800, height: 460)

    // Window 42 where it was when capture started, on the main display.
    private static let start = WindowSnapshot(frame: Fixtures.w42.frame, displays: [Fixtures.main])

    // Window 42 moved 100 points right on the main display.
    private static let moved = WindowSnapshot(
        frame: Fixtures.rect(200, 100, 1440, 900), displays: [Fixtures.main])

    // The script the brief walks through: still, moved, then closed.
    private static let stillMovedClosed: [FakeReader.Answer] = [
        .window(start), .window(moved), .window(nil),
    ]

    // A frame delivered after the tracker returns: the next event when
    // the capture is still open.
    private static let marker = Frame(
        windowID: 42, sequence: 7, width: 1, height: 1, bytesPerRow: 4, dirtyRects: [],
        pixels: Data(count: 4))

    // What a test's closure gives, in order: the last repeats, and with
    // none, `fallback`.
    private final class Script<Value: Sendable>: Sendable {
        private let values: Mutex<[Value]>
        private let fallback: Value

        init(_ values: [Value], otherwise fallback: Value) {
            self.values = Mutex(values)
            self.fallback = fallback
        }

        func next() -> Value {
            values.withLock { values in
                values.count > 1 ? values.removeFirst() : values.first ?? fallback
            }
        }
    }

    // Every configuration the tracker applied, in order.
    private final class AppliedLog: Sendable {
        private let configs = Mutex<[CaptureConfig]>([])

        var applied: [CaptureConfig] {
            configs.withLock { $0 }
        }

        func record(_ config: CaptureConfig) {
            configs.withLock { $0.append(config) }
        }
    }

    // What one run of the tracker did.
    private struct Run {
        let applied: [CaptureConfig]
        let events: [CaptureEvent]
        let slept: [Duration]
        let requested: [UInt32]
    }

    @Test("a window that moved is captured where it is now, once")
    func movedWindowApplied() async throws {
        let run = try await Self.track(Self.stillMovedClosed)

        let expected = try #require(
            CaptureGeometry.configuration(
                window: Self.moved.frame, displays: [Fixtures.main], pane: Self.pane))
        #expect(run.applied == [expected])
    }

    @Test("a window that closed ends the capture")
    func closedWindowEnds() async throws {
        let run = try await Self.track(Self.stillMovedClosed)

        #expect(run.events == [.ended(.windowClosed)])
    }

    @Test("the tracker reads the shared window once a second")
    func pollsEverySecond() async throws {
        let run = try await Self.track(Self.stillMovedClosed)

        #expect(run.slept == [.seconds(1), .seconds(1), .seconds(1)])
        #expect(run.requested == [42, 42, 42])
    }

    @Test("a window that moved to another display ends the capture")
    func leftDisplayEnds() async throws {
        let other = WindowSnapshot(
            frame: Fixtures.rect(1500, 100, 1440, 900), displays: [Fixtures.main, Fixtures.right])

        let run = try await Self.track([.window(other)])

        #expect(run.applied.isEmpty)
        #expect(run.events == [.ended(.leftDisplay)])
    }

    @Test("a window that can't be read ends the capture as failed")
    func readerFailureEnds() async throws {
        let run = try await Self.track([.failure(.failed)])

        #expect(run.events == [.ended(.failed)])
    }

    @Test("a pane resized between ticks reconfigures the capture")
    func resizedPaneApplied() async throws {
        let resized = PixelSize(width: 1000, height: 580)
        let answers: [FakeReader.Answer] = [.window(Self.start), .window(Self.start), .window(nil)]

        let run = try await Self.track(answers, panes: [Self.pane, resized])

        let expected = try #require(
            CaptureGeometry.configuration(
                window: Fixtures.w42.frame, displays: [Fixtures.main], pane: resized))
        #expect(run.applied == [expected])
    }

    @Test("a configuration is applied once, not again on later ticks")
    func appliedOnce() async throws {
        let answers: [FakeReader.Answer] = [
            .window(Self.start), .window(Self.moved), .window(Self.moved), .window(nil),
        ]

        let run = try await Self.track(answers)

        let expected = try #require(
            CaptureGeometry.configuration(
                window: Self.moved.frame, displays: [Fixtures.main], pane: Self.pane))
        #expect(run.applied == [expected])
    }

    @Test(
        "a session that stops capture during a read gets no apply and no end",
        arguments: [
            FakeReader.Answer.cancelling(.window(moved)),
            .cancelling(.window(nil)),
            .cancelling(.failure(.failed)),
        ]
    )
    func cancelDuringRead(answer: FakeReader.Answer) async throws {
        let reader = FakeReader([answer])
        let tracker = CaptureTracker(
            windowID: 42, reader: reader, sleeper: FakePollSleeper(.immediate),
            clock: FakeInputClock())
        let log = AppliedLog()
        let (sink, events) = FrameSink.make()
        let current = try Self.current()

        await Task {
            await tracker.run(
                from: current, pane: { Self.pane }, apply: { log.record($0) }, sink: sink)
        }.value

        #expect(log.applied.isEmpty)
        #expect(reader.requested == [42])
        #expect(await Self.nextEvent(sink, events) == .frame(Self.marker))
    }

    @Test("a session that stops capture during an apply gets no further poll and no end")
    func cancelDuringApply() async throws {
        let reader = FakeReader([.window(Self.moved), .window(nil)])
        let sleeper = FakePollSleeper(.immediate)
        let tracker = CaptureTracker(
            windowID: 42, reader: reader, sleeper: sleeper, clock: FakeInputClock())
        let log = AppliedLog()
        let (sink, events) = FrameSink.make()
        let current = try Self.current()

        await Task {
            await tracker.run(
                from: current, pane: { Self.pane },
                apply: { config in
                    log.record(config)
                    withUnsafeCurrentTask { $0?.cancel() }
                }, sink: sink)
        }.value

        #expect(log.applied.count == 1)
        #expect(sleeper.recorded == [.seconds(1)])
        #expect(await Self.nextEvent(sink, events) == .frame(Self.marker))
    }

    @Test("a sleep that fails other than by cancelling ends the capture as failed")
    func sleepFailureEnds() async throws {
        let reader = FakeReader([.window(Self.start)])
        let tracker = CaptureTracker(
            windowID: 42, reader: reader, sleeper: FakePollSleeper(.failing),
            clock: FakeInputClock())
        let (sink, events) = FrameSink.make()

        await tracker.run(
            from: try Self.current(), pane: { Self.pane }, apply: { _ in }, sink: sink)

        #expect(await Self.nextEvent(sink, events) == .ended(.failed))
        #expect(reader.requested.isEmpty)
    }

    @Test("an unchanged window is polled, unapplied, until the sleeper stops")
    func unchangedUntilSleeperStops() async throws {
        let reader = FakeReader([.window(Self.start)])
        let sleeper = FakePollSleeper(.immediate, limit: 3)
        let tracker = CaptureTracker(
            windowID: 42, reader: reader, sleeper: sleeper, clock: FakeInputClock())
        let log = AppliedLog()
        let (sink, events) = FrameSink.make()

        await tracker.run(
            from: try Self.current(), pane: { Self.pane }, apply: { log.record($0) }, sink: sink)

        #expect(sleeper.recorded.count == 4)
        #expect(reader.requested == [42, 42, 42])
        #expect(log.applied.isEmpty)
        #expect(await Self.nextEvent(sink, events) == .frame(Self.marker))
    }

    @Test("a wake reads the window and the pane at once, before the poll is due")
    func wakeReadsAtOnce() async throws {
        let resized = PixelSize(width: 1000, height: 580)
        let reader = FakeReader([.window(Self.start)])
        let tracker = CaptureTracker(
            windowID: 42, reader: reader, sleeper: FakePollSleeper(.never), clock: FakeInputClock())
        let applied = WaitableList<CaptureConfig>()
        let wakeup = TrackerWakeup()
        let (sink, _) = FrameSink.make()
        let current = try Self.current()

        let task = Task {
            await tracker.run(
                from: current, pane: { resized }, apply: { applied.append($0) }, sink: sink,
                wakes: wakeup)
        }
        wakeup.signal()
        await applied.wait(forCount: 1)
        task.cancel()
        await task.value

        let expected = try #require(
            CaptureGeometry.configuration(
                window: Fixtures.w42.frame, displays: [Fixtures.main], pane: resized))
        #expect(applied.elements == [expected])
        #expect(reader.requested == [42])
    }

    @Test("cancelling the tracker returns without ending the capture")
    func cancelReturnsQuietly() async throws {
        let reader = FakeReader([.window(nil)])
        let tracker = CaptureTracker(
            windowID: 42, reader: reader, sleeper: FakePollSleeper(.never), clock: FakeInputClock())
        let (sink, events) = FrameSink.make()
        let current = try Self.current()

        let task = Task {
            await tracker.run(from: current, pane: { Self.pane }, apply: { _ in }, sink: sink)
        }
        task.cancel()
        await task.value

        // Still open: a frame delivered now is the next event.
        #expect(await Self.nextEvent(sink, events) == .frame(Self.marker))
        #expect(reader.requested.isEmpty)
    }

    // Runs a tracker of window 42, captured as `config` (by default, as at
    // `start` into an 800 × 460 pane), against `answers` until it returns.
    // Each tick's pane is the next of `panes`, and the panel or sheet shown
    // with the window the next of `panels` (none by default); the last of
    // each repeats.
    private static func track(
        _ answers: [FakeReader.Answer], panes: [PixelSize] = [pane],
        from config: CaptureConfig? = nil, panels: [PanelMatch?] = []
    ) async throws -> Run {
        let reader = FakeReader(answers)
        let sleeper = FakePollSleeper(.immediate)
        let log = AppliedLog()
        let paneScript = Script(panes, otherwise: pane)
        let panelScript = Script(panels, otherwise: nil)
        let (sink, events) = FrameSink.make()
        let tracker = CaptureTracker(
            windowID: 42, reader: reader, sleeper: sleeper, clock: FakeInputClock())
        let first = try config ?? current()

        await tracker.run(
            from: first, pane: { paneScript.next() }, panel: { panelScript.next() },
            apply: { log.record($0) }, sink: sink)

        var collected: [CaptureEvent] = []
        for await event in events {
            collected.append(event)
        }
        return Run(
            applied: log.applied, events: collected, slept: sleeper.recorded,
            requested: reader.requested)
    }

    // Delivers `marker`, then returns the next event: the marker while the
    // capture is open, otherwise the event that ended it. Never waits for
    // the tracker.
    private static func nextEvent(_ sink: FrameSink, _ events: AsyncStream<CaptureEvent>)
        async -> CaptureEvent?
    {
        sink.deliver(marker)
        var iterator = events.makeAsyncIterator()
        return await iterator.next()
    }

    // How the TextEdit document is captured on the main display into an
    // 800 × 460 pane, with `sheets` if given.
    private static func document(with sheets: [Rect] = []) throws -> CaptureConfig {
        try #require(
            CaptureGeometry.configuration(
                window: Fixtures.document, displays: [Fixtures.main], pane: pane,
                including: sheets))
    }

    // How window 42 is captured on the main display into an 800 × 460 pane.
    private static func current() throws -> CaptureConfig {
        try #require(
            CaptureGeometry.configuration(
                window: Fixtures.w42.frame, displays: [Fixtures.main], pane: pane))
    }
}

// A panel or sheet that joins the window in the picture, and leaves it.
extension CaptureTrackerTests {
    @Test("a sheet that opens is captured with the window, and the window alone once it closes")
    func sheetOpensThenCloses() async throws {
        let answers: [FakeReader.Answer] = [
            .window(Fixtures.documentWithSheet), .window(Fixtures.documentWithSheet), .window(nil),
        ]

        let run = try await Self.track(
            answers, from: try Self.document(), panels: [Fixtures.sheetMatch, nil])

        #expect(
            run.applied == [try Self.document(with: [Fixtures.exportSheet]), try Self.document()])
    }

    @Test("a sheet that stays open reconfigures the capture once")
    func openSheetAppliedOnce() async throws {
        let answers: [FakeReader.Answer] = [
            .window(Fixtures.documentWithSheet), .window(Fixtures.documentWithSheet),
            .window(Fixtures.documentWithSheet), .window(nil),
        ]

        let run = try await Self.track(
            answers, from: try Self.document(), panels: [Fixtures.sheetMatch])

        #expect(run.applied == [try Self.document(with: [Fixtures.exportSheet])])
    }
}
