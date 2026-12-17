import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

extension SessionStateTests {
    // The queue of list requests: one read at a time, each request
    // answered once, and nothing read or answered once the session ends.
    @Suite("Session state: lists", .timeLimit(.minutes(1)))
    struct Lists {
        // Any answer: these tests only count them.
        static let answer = Message.listReply(1, [])

        // A session's state with fakes for what it closes and logs.
        static func state() -> SessionState {
            SessionState(
                connection: FakeConnection([]), registry: ShareRegistry { _ in },
                log: RecordingLog())
        }

        @Test("a list queued after the last has answered starts a new read")
        func slotFreedWhenIdle() async {
            let state = Self.state()
            let answers = WaitableList<Message>()

            await state.queueList({ Self.answer }, answer: { answers.append($0) })
            await state.drain()
            await state.queueList({ Self.answer }, answer: { answers.append($0) })
            await state.drain()

            #expect(answers.elements.count == 2)
            #expect(await state.workerCount == 0)
        }

        @Test("once the session is ending, a list isn't read")
        func noListWhileEnding() async {
            let state = Self.state()
            let reads = WaitableList<Void>()

            await state.finish(.peerClosed)
            await state.queueList(
                {
                    reads.append(())
                    return Self.answer
                }, answer: { _ in })
            await state.drain()

            #expect(reads.elements.isEmpty)
            #expect(await state.workerCount == 0)
        }

        // The first read stops on its cancellation, as placing does, and
        // gives an answer anyway: only the session ending keeps it unsent.
        @Test("the session ending cancels the read, which answers nothing, and reads no other")
        func endCancelsRead() async {
            let state = Self.state()
            let gate = Gate(.held)
            let reads = WaitableList<Bool>()
            let answers = WaitableList<Message>()

            await state.queueList(
                {
                    await gate.pass()
                    reads.append(Task.isCancelled)
                    return Self.answer
                }, answer: { answers.append($0) })
            await gate.waitForArrivals(1)
            await state.queueList(
                {
                    reads.append(Task.isCancelled)
                    return Self.answer
                }, answer: { answers.append($0) })
            await state.finish(.peerClosed)
            await state.drain()

            #expect(reads.elements == [true])
            #expect(answers.elements.isEmpty)
            #expect(await state.workerCount == 0)
        }
    }
}
