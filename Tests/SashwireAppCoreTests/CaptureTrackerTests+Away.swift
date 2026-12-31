import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

// A window the tracker can't read ends the capture; `away` says whether it
// went off screen (the Dock, a hidden app, another Space) or is nowhere.
@Suite("Capture tracker: a window that is gone", .timeLimit(.minutes(1)))
struct CaptureTrackerAwayTests {
    typealias Fixtures = AppCoreFixtures

    // The events a tracker of a window that can't be read sends, with the
    // given answer to `away`.
    private static func events(away: Bool) async throws -> [CaptureEvent] {
        let config = try #require(
            CaptureGeometry.configuration(
                window: Fixtures.w42.frame, displays: [Fixtures.main],
                pane: PixelSize(width: 800, height: 460)))
        let (sink, events) = FrameSink.make()
        let tracker = CaptureTracker(
            windowID: 42, reader: FakeReader([.window(nil)]),
            sleeper: FakePollSleeper(.immediate), clock: FakeInputClock())

        await tracker.run(
            from: config, pane: { PixelSize(width: 800, height: 460) }, apply: { _ in },
            sink: sink, away: { away })

        var collected: [CaptureEvent] = []
        for await event in events {
            collected.append(event)
        }
        return collected
    }

    @Test("a window that went off screen ends the capture as left the screen")
    func offScreenEnds() async throws {
        #expect(try await Self.events(away: true) == [.ended(.leftScreen)])
    }

    @Test("a window that is nowhere still ends as closed")
    func nowhereEndsClosed() async throws {
        #expect(try await Self.events(away: false) == [.ended(.windowClosed)])
    }
}
