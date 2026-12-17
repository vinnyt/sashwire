import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

// The time a terminal read returned, which an input event carries through
// the inbox for the round trip probe.
@Suite("Show inbox: read times", .timeLimit(.minutes(1)))
struct ShowInboxReadTimeTests {
    // Starts `nextTimed()` in a task and returns it once it is suspended,
    // waiting for an event. Yields instead of sleeping, so no clock is
    // involved.
    private static func waitingNextTimed(on inbox: ShowInbox) async -> Task<TimedEvent?, Never> {
        let task = Task { await inbox.nextTimed() }
        while await !inbox.hasWaiter {
            await Task.yield()
        }
        return task
    }

    @Test("an event posted with its read's time carries it out, queued or handed straight over")
    func readTimeCarriesOut() async throws {
        let stopwatch = FakeStopwatch()
        let inbox = ShowInbox(stopwatch: stopwatch)
        stopwatch.advance(by: .milliseconds(5))
        let read = Duration.milliseconds(2)

        await inbox.post(.input(Data("a".utf8)), readAt: read)
        let queued = try #require(await inbox.nextTimed())
        #expect(queued.readAt == read)
        #expect(queued.waited == .zero)

        let waiting = await Self.waitingNextTimed(on: inbox)
        await inbox.post(.input(Data("a".utf8)), readAt: read)
        let handed = try #require(await waiting.value)
        #expect(handed.readAt == read)
        #expect(handed.waited == .zero)

        await inbox.post(.input(Data("a".utf8)))
        let plain = try #require(await inbox.nextTimed())
        #expect(plain.readAt == nil)
    }
}
