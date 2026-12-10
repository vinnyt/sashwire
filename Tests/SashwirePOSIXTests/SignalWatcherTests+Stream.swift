import Foundation
import Testing

@testable import SashwirePOSIX

// The signal stream: a watcher's events as a stream whose consumer stopping
// stops the watcher. In the serialized signal suite, as it changes
// SIGWINCH's disposition.
extension SignalWatcherTests {
    @Test(
        "a signal stream delivers events as mapped, and its consumer stopping puts back the disposition"
    )
    func streamStopsWithConsumer() async throws {
        let original = try replaceDisposition(of: SIGWINCH, with: markedDefaultDisposition())
        defer { restoreDisposition(of: SIGWINCH, to: original) }
        let events = SignalStream.start([SIGWINCH]) { "\($0)" }
        let (seen, seenFeed) = AsyncStream.makeStream(of: String.self)
        let consumer = Task {
            for await event in events {
                seenFeed.yield(event)
            }
        }
        #expect(try SignalDisposition(of: SIGWINCH).handler == SignalDisposition.ignored)

        try #require(kill(getpid(), SIGWINCH) == 0)
        var seenEvents = seen.makeAsyncIterator()
        #expect(await seenEvents.next() == "\(SignalEvent.windowChanged)")
        consumer.cancel()
        await consumer.value

        #expect(
            try SignalDisposition(of: SIGWINCH) == SignalDisposition(markedDefaultDisposition()))
    }

    @Test("a signal stream ends when its watcher can't watch")
    func streamEndsWithWatcher() async {
        let watcher = SignalWatcher.start([SIGWINCH]) { () throws(SystemError) -> Int32 in
            throw SystemError(call: "kqueue", code: EMFILE)
        }

        var received: [SignalEvent] = []
        for await event in SignalStream.events(of: watcher, as: { $0 }) {
            received.append(event)
        }

        #expect(received.isEmpty)
    }
}
