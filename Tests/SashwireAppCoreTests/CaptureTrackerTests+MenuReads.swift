import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

// How often the tracker asks the app's Accessibility for its panel or
// sheet, and how it treats a read that fails, while menus come and go.
extension CaptureTrackerMenusTests {
    // While the app tracks a menu, a panel may still take the focus (a
    // menu that never closes, such as an overlay at the menu level).
    @Test("while a menu stays open, the panel or sheet is still read once a second")
    func panelReadWhileOpen() async throws {
        let panels = Panels([nil, CaptureTrackingMenusTests.openMatch])
        let snapshot = WindowSnapshot(
            frame: Fixtures.document, displays: [Fixtures.main],
            appWindows: Self.withMenu.appWindows + [CaptureTrackingMenusTests.panelWindow])

        let clock = FakeInputClock()
        let run = try await Self.observe(
            panels: panels, reader: FakeReader([.window(snapshot)]),
            sleeper: FakePollSleeper(.immediate, limit: 11, advancing: clock), clock: clock)

        let widened = try Self.widened()
        let panel = try #require(
            CaptureGeometry.panelConfiguration(
                panel: [CaptureTrackingMenusTests.panelFrame], over: Fixtures.document,
                displays: [Fixtures.main], pane: Self.pane)
        ).filtered(.app(excluding: [42, 50]))
        #expect(panels.count == 2)
        #expect(run.applied == [widened, panel])
    }

    // CAS-110 review 2, Minor 5: key ups, or plain wakes, less than
    // `menuInterval` apart leave no wait slept.
    @Test("while a menu stays open, the panel or sheet is read once a second, however woken")
    func panelReadWhileWoken() async throws {
        let panels = Panels([nil])
        let sleeper = FakePollSleeper(.stepped)
        let clock = FakeInputClock()
        let wakeup = TrackerWakeup()
        let task = try Self.start(
            panels: panels, reader: FakeReader([.window(Self.withMenu)]), sleeper: sleeper,
            clock: clock, wakes: wakeup)

        await sleeper.waitForParks(1)
        sleeper.advance()
        for wake in 1...25 {
            await sleeper.waitForParks(wake + 1)
            clock.advance(by: .milliseconds(50))
            wakeup.ask(.keyUp)
        }
        await sleeper.waitForParks(27)
        task.cancel()
        await task.value

        #expect(panels.count == 2)
    }

    // CAS-110 review 3, Minor 2: reads a second apart, the last ask is a
    // second old when the menu comes.
    @Test("the read that first finds a menu open doesn't ask for the panel or sheet")
    func noPanelReadOnMenu() async throws {
        let panels = Panels([nil])
        let reader = FakeReader(
            [Self.document, Self.withMenu, Self.withMenu, Self.document].map { .window($0) })
        let clock = FakeInputClock()

        _ = try await Self.observe(
            panels: panels, reader: reader,
            sleeper: FakePollSleeper(.immediate, limit: 4, advancing: clock), clock: clock)

        #expect(panels.count == 2)
    }

    // A press opens menus; a release opens or closes panels and sheets.
    // The press comes long after the panel was last asked for.
    @Test(
        "a press's follow-up reads don't ask for the panel or sheet; a release's do",
        arguments: [(ReadRequest.press, 1), (.release, 4)])
    func followUpPanelReads(request: ReadRequest, panelReads: Int) async throws {
        let panels = Panels([nil])
        let clock = FakeInputClock()
        let sleeper = FakePollSleeper(.stepped, advancing: clock)
        let wakeup = TrackerWakeup()
        let task = try Self.start(panels: panels, sleeper: sleeper, clock: clock, wakes: wakeup)

        await sleeper.waitForParks(1)
        sleeper.advance()
        await sleeper.waitForParks(2)
        clock.advance(by: .seconds(2))
        wakeup.ask(request)
        await sleeper.waitForParks(3)
        for _ in 0..<3 {
            sleeper.advance()
            await sleeper.waitForPark()
        }
        task.cancel()
        await task.value

        #expect(panels.count == panelReads)
    }

    // A key opens a menu, or a completion list comes, a moment after it
    // is typed.
    @Test("a key up has the tracker read at once, and once more 250 ms later")
    func keyUpFollowUp() async throws {
        let reader = FakeReader([.window(Self.document)])
        let sleeper = FakePollSleeper(.stepped)
        let wakeup = TrackerWakeup()
        let task = try Self.start(reader: reader, sleeper: sleeper, wakes: wakeup)

        await sleeper.waitForParks(1)
        wakeup.ask(.keyUp)
        await sleeper.waitForParks(2)
        sleeper.advance()
        await sleeper.waitForParks(3)
        task.cancel()
        await task.value

        #expect(sleeper.recorded == [.seconds(1), .milliseconds(250), .seconds(1)])
        #expect(reader.requested == [42, 42])
    }

    // ScreenCaptureKit is read ten times a second while a menu is open: a
    // read that fails once then doesn't end the share.
    @Test("a read that fails while a menu is open is tried again a second later")
    func failedFastReadRetried() async throws {
        let reader = FakeReader([.window(Self.withMenu), .failure(.failed), .window(Self.document)])
        let sleeper = FakePollSleeper(.immediate, limit: 3)

        let run = try await Self.observe(reader: reader, sleeper: sleeper)

        #expect(run.applied == [try Self.widened(), try Self.window()])
        #expect(run.ended == nil)
        #expect(
            Array(sleeper.recorded.prefix(3)) == [.seconds(1), .milliseconds(100), .seconds(1)])
    }

    @Test("a second read failing in a row ends the capture as failed")
    func secondFailureEnds() async throws {
        let reader = FakeReader([.window(Self.withMenu), .failure(.failed), .failure(.failed)])

        let run = try await Self.observe(
            reader: reader, sleeper: FakePollSleeper(.immediate, limit: 5))

        #expect(run.ended == .failed)
    }

    // What a tracker run applied, and how it ended its capture, if it did.
    struct Observed {
        let applied: [CaptureConfig]
        let ended: CaptureEnd?
    }

    // Runs a tracker of the document, captured alone and read by `reader`,
    // with `panels` the panels read, telling the time by `clock`, until
    // its sleeper stops it.
    static func observe(
        panels: Panels = Panels([nil]), reader: FakeReader, sleeper: FakePollSleeper,
        clock: FakeInputClock = FakeInputClock()
    ) async throws -> Observed {
        let applied = WaitableList<CaptureConfig>()
        let tracker = CaptureTracker(windowID: 42, reader: reader, sleeper: sleeper, clock: clock)
        let (sink, events) = FrameSink.make()

        await tracker.run(
            from: try window(), pane: { pane }, panel: { panels.next() },
            apply: { applied.append($0) }, sink: sink)

        // Ends it, if the tracker didn't, so the events finish.
        sink.end(.windowClosed)
        var ended: CaptureEnd?
        for await case .ended(let reason) in events where reason != .windowClosed {
            ended = reason
        }
        return Observed(applied: applied.elements, ended: ended)
    }

    // Starts a tracker of the document, captured alone and read by
    // `reader`, with `panels` the panels read, woken by `wakes`, telling
    // the time by `clock`.
    static func start(
        panels: Panels = Panels([nil]), reader: FakeReader = FakeReader([.window(document)]),
        sleeper: FakePollSleeper, clock: FakeInputClock = FakeInputClock(),
        wakes: TrackerWakeup
    ) throws -> Task<Void, Never> {
        let tracker = CaptureTracker(windowID: 42, reader: reader, sleeper: sleeper, clock: clock)
        let (sink, _) = FrameSink.make()
        let current = try window()
        return Task {
            await tracker.run(
                from: current, pane: { pane }, panel: { panels.next() }, apply: { _ in },
                sink: sink, wakes: wakes)
        }
    }
}
