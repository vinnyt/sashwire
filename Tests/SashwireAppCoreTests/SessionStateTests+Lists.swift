import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

extension SessionStateTests {
    // The queue of list requests: one read at a time, the requests that
    // come meanwhile answered from the next, each once, and nothing read
    // or answered once the session ends.
    @Suite("Session state: lists", .timeLimit(.minutes(1)))
    struct Lists {
        // Any read: these tests only count reads and answers.
        static let list = WindowList(.success([]))

        // A session's state with fakes for what it closes and logs.
        static func state() -> SessionState {
            SessionState(
                connection: FakeConnection([]), registry: ShareRegistry { _ in },
                log: RecordingLog())
        }

        // Queues a list whose read waits at `gate`, then one that waits
        // for the next read, each answer holding a token of its own;
        // returns the tokens, held weakly.
        private static func queueHolding(on state: SessionState, gate: Gate) async -> [WeakToken] {
            let running = ListToken()
            let waiting = ListToken()
            let read: @Sendable () async -> WindowList = {
                await gate.pass()
                return Self.list
            }
            await state.queueList(1, read: read, answer: { [running] _ in _ = running })
            await gate.waitForArrivals(1)
            await state.queueList(2, read: read, answer: { [waiting] _ in _ = waiting })
            return [WeakToken(token: running), WeakToken(token: waiting)]
        }

        // An answer holds the session, which holds its state: a list left
        // waiting would keep an ended session alive.
        @Test("a session that ends with lists waiting lets go of what their answers hold")
        func endLetsGoOfLists() async {
            let state = Self.state()
            let gate = Gate(.held)
            let tokens = await Self.queueHolding(on: state, gate: gate)

            await state.finish(.peerClosed)
            await state.drain()

            #expect(tokens.allSatisfy { $0.token == nil })
        }

        @Test("a list queued after the last has answered starts a new read")
        func slotFreedWhenIdle() async {
            let state = Self.state()
            let answers = WaitableList<Message>()

            await state.queueList(1, read: { Self.list }, answer: { answers.append($0) })
            await state.drain()
            await state.queueList(2, read: { Self.list }, answer: { answers.append($0) })
            await state.drain()

            #expect(answers.elements == [Self.list.answer(1), Self.list.answer(2)])
            #expect(await state.workerCount == 0)
        }

        // The request loop goes on handling messages after a teardown that
        // started elsewhere, until the connection closes.
        @Test("once the session is ending, a list request is neither read nor answered")
        func noListWhileEnding() async {
            let state = Self.state()
            let reads = WaitableList<Void>()
            let answers = WaitableList<Message>()

            await state.finish(.peerClosed)
            await state.queueList(
                1,
                read: {
                    reads.append(())
                    return Self.list
                }, answer: { answers.append($0) })
            await state.drain()

            #expect(reads.elements.isEmpty)
            #expect(answers.elements.isEmpty)
            #expect(await state.workerCount == 0)
        }

        // The first read stops on its cancellation, as placing does, and
        // gives a list anyway: only the session ending keeps it unsent.
        @Test("the session ending cancels the read, which answers nothing, and reads no other")
        func endCancelsRead() async {
            let state = Self.state()
            let gate = Gate(.held)
            let reads = WaitableList<Bool>()
            let answers = WaitableList<Message>()
            let read: @Sendable () async -> WindowList = {
                await gate.pass()
                reads.append(Task.isCancelled)
                return Self.list
            }

            await state.queueList(1, read: read, answer: { answers.append($0) })
            await gate.waitForArrivals(1)
            await state.queueList(2, read: read, answer: { answers.append($0) })
            await state.finish(.peerClosed)
            await state.drain()

            #expect(reads.elements == [true])
            #expect(answers.elements.isEmpty)
            #expect(await state.workerCount == 0)
        }
    }
}

// Something a list's answer holds, to see when it is let go.
private final class ListToken: Sendable {}

// A token held weakly: nil once nothing else holds it.
private struct WeakToken {
    weak var token: ListToken?
}
