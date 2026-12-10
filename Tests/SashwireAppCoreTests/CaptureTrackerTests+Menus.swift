import SashwireCore
import SashwireTestSupport
import Synchronization
import Testing

@testable import SashwireAppCore

// The tracker follows the app's menus, which it finds among the app's
// windows in each read (`OpenMenus`): it reads about 30, 100 and 250 ms
// after a posted press or release, every 100 ms while a menu is open, and
// while one stays open doesn't ask the app for its panel or sheet.
@Suite("Capture tracker: menus", .timeLimit(.minutes(1)))
struct CaptureTrackerMenusTests {
    typealias Fixtures = AppCoreFixtures

    static let pane = PixelSize(width: 800, height: 460)

    // A context menu reaching past the document's bottom-right corner.
    static let menu = Fixtures.rect(900, 450, 250, 300)

    // The document read alone, and with the menu open.
    static let document = snapshot(menus: [])
    static let withMenu = snapshot(menus: [menu])

    // The panels a test's closure gives, in order: the last repeats.
    final class Panels: Sendable {
        private let values: Mutex<[PanelMatch?]>
        private let calls = Mutex(0)

        init(_ values: [PanelMatch?]) {
            self.values = Mutex(values)
        }

        // How many times it was asked.
        var count: Int {
            calls.withLock { $0 }
        }

        func next() -> PanelMatch? {
            calls.withLock { $0 += 1 }
            return values.withLock { values in
                values.count > 1 ? values.removeFirst() : values.first.flatMap { $0 }
            }
        }
    }

    @Test("a menu that opens widens the picture, and closing it narrows it again")
    func menuOpensThenCloses() async throws {
        let applied = WaitableList<CaptureConfig>()
        let reader = FakeReader([.window(Self.withMenu), .window(Self.document)])
        let tracker = CaptureTracker(
            windowID: 42, reader: reader, sleeper: FakePollSleeper(.immediate, limit: 2),
            clock: FakeInputClock())
        let (sink, _) = FrameSink.make()

        await tracker.run(
            from: try Self.window(), pane: { Self.pane }, apply: { applied.append($0) },
            sink: sink)

        #expect(applied.elements == [try Self.widened(), try Self.window()])
    }

    @Test("reads come every 100 ms while a menu is open, and every second otherwise")
    func fastWhileOpen() async throws {
        let reader = FakeReader(
            [Self.document, Self.withMenu, Self.withMenu, Self.document].map { .window($0) })
        let sleeper = FakePollSleeper(.immediate, limit: 5)

        try await Self.track(reader: reader, sleeper: sleeper)

        let second = Duration.seconds(1)
        let tenth = Duration.milliseconds(100)
        #expect(Array(sleeper.recorded.prefix(5)) == [second, second, tenth, tenth, second])
    }

    // A window of the app at the menu level that stays open far from the
    // window, such as another document's menu or an overlay.
    @Test("a menu that doesn't count leaves reads a second apart")
    func farMenuSlow() async throws {
        let far = Fixtures.appWindow(51, Fixtures.rect(1100, 100, 200, 200), layer: 101)
        let reader = FakeReader([
            .window(
                WindowSnapshot(
                    frame: Fixtures.document, displays: [Fixtures.main],
                    appWindows: [far, Fixtures.appWindow(42, Fixtures.document)]))
        ])
        let sleeper = FakePollSleeper(.immediate, limit: 3)

        try await Self.track(reader: reader, sleeper: sleeper)

        #expect(Array(sleeper.recorded.prefix(3)) == [.seconds(1), .seconds(1), .seconds(1)])
    }

    // The app tracks its open menu: its focus stays as it is, and the
    // fast reads never wait for the app's Accessibility.
    @Test("while a menu stays open, a read doesn't ask for the panel or sheet")
    func noPanelReadWhileOpen() async throws {
        let panels = Panels([nil])
        let reader = FakeReader(
            [Self.withMenu, Self.withMenu, Self.withMenu, Self.document].map { .window($0) })

        try await Self.track(
            panels: panels, reader: reader, sleeper: FakePollSleeper(.immediate, limit: 4))

        #expect(reader.requested == [42, 42, 42, 42])
        #expect(panels.count == 2)
    }

    // A menu opens on a press, a panel or sheet on a release; the app
    // acts a few milliseconds after the event is posted.
    @Test("a posted press has the tracker read about 30, 100 and 250 ms later")
    func followUpReads() async throws {
        let reader = FakeReader([.window(Self.document)])

        let slept = try await Self.stepAfterPress(reader: reader, reads: 3)

        let follow: [Duration] = [.milliseconds(30), .milliseconds(70), .milliseconds(150)]
        #expect(slept == [.seconds(1)] + follow + [.seconds(1)])
        #expect(reader.requested == [42, 42, 42])
    }

    @Test("a press wakes a waiting tracker, which reads only 30 ms later")
    func pressWakesWaitingTracker() async throws {
        let reader = FakeReader([.window(Self.document)])

        let slept = try await Self.stepAfterPress(reader: reader, reads: 0)

        #expect(slept == [.seconds(1), .milliseconds(30)])
        #expect(reader.requested.isEmpty)
    }

    @Test("with a menu open, a follow-up read waits no longer than 100 ms")
    func followUpsKeepFastRate() async throws {
        let slept = try await Self.stepAfterPress(
            reader: FakeReader([.window(Self.withMenu)]), reads: 3)

        let follow: [Duration] = [.milliseconds(30), .milliseconds(70), .milliseconds(100)]
        #expect(slept == [.seconds(1)] + follow + [.milliseconds(100)])
    }

    // A key up, or a resize, wakes the tracker for one read at once.
    @Test("a plain wake between a press's follow-ups reads at once and keeps them")
    func plainWakeKeepsFollowUps() async throws {
        let slept = try await Self.stepAfterPress(
            reader: FakeReader([.window(Self.document)]), reads: 1, thenSignal: true)

        let follow: [Duration] = [.milliseconds(30), .milliseconds(70)]
        #expect(slept == [.seconds(1)] + follow + [.milliseconds(70)])
    }

    // Runs a tracker of the document read by `reader` until it waits for
    // its first read; asks for `request`'s reads, then lets `reads` reads
    // through, one at a time, then wakes it plainly if `thenSignal`. The
    // waits it asked for.
    static func stepAfterPress(
        _ request: ReadRequest = .press, reader: FakeReader, reads: Int, thenSignal: Bool = false
    ) async throws -> [Duration] {
        let sleeper = FakePollSleeper(.stepped)
        let wakeup = TrackerWakeup()
        let tracker = CaptureTracker(
            windowID: 42, reader: reader, sleeper: sleeper, clock: FakeInputClock())
        let (sink, _) = FrameSink.make()
        let current = try window()

        let task = Task {
            await tracker.run(
                from: current, pane: { pane }, apply: { _ in }, sink: sink, wakes: wakeup)
        }
        await sleeper.waitForParks(1)
        wakeup.ask(request)
        await sleeper.waitForParks(2)
        for _ in 0..<reads {
            sleeper.advance()
            await sleeper.waitForPark()
        }
        if thenSignal {
            wakeup.signal()
            await sleeper.waitForParks(3 + reads)
        }
        task.cancel()
        await task.value
        return sleeper.recorded
    }

    // Runs a tracker of the document, captured alone and read by
    // `reader`, until its sleeper stops it, with `panels` the panels read.
    static func track(
        panels: Panels = Panels([nil]), reader: FakeReader, sleeper: FakePollSleeper
    ) async throws {
        let tracker = CaptureTracker(
            windowID: 42, reader: reader, sleeper: sleeper, clock: FakeInputClock())
        let (sink, _) = FrameSink.make()

        await tracker.run(
            from: try window(), pane: { pane }, panel: { panels.next() }, apply: { _ in },
            sink: sink)
    }

    // The document on the main display, with the app's `menus` open.
    static func snapshot(menus: [Rect]) -> WindowSnapshot {
        let open = menus.enumerated().map { index, frame in
            Fixtures.appWindow(UInt32(50 + index), frame, layer: 101)
        }
        return WindowSnapshot(
            frame: Fixtures.document, displays: [Fixtures.main],
            appWindows: open + [Fixtures.appWindow(42, Fixtures.document)])
    }

    // The document captured alone.
    static func window() throws -> CaptureConfig {
        try #require(
            CaptureGeometry.configuration(
                window: Fixtures.document, displays: [Fixtures.main], pane: pane))
    }

    // The document captured with the menu.
    static func widened() throws -> CaptureConfig {
        try #require(
            CaptureGeometry.configuration(
                window: Fixtures.document, displays: [Fixtures.main], pane: pane,
                including: [menu]))
    }
}
