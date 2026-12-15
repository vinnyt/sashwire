import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

@Suite("Answer limit", .timeLimit(.minutes(1)))
struct AnswerLimitTests {
    @Test("an answer in time is given, the limit's sleep is stopped and the link stays open")
    func answerInTime() async throws {
        let link = FakeLink([.message(.listReply(1, []))])
        let appLink = AppLink(link)
        let timer = FakeSleeper(.never)

        let answer = try await AnswerLimit(timer: timer).answer(from: appLink) {
            () throws(CLIFailure) in try await appLink.reply()
        }

        #expect(answer == .listReply(1, []))
        #expect(timer.recorded == [AnswerLimit.duration])
        #expect(timer.cancelledCount == 1)
        #expect(link.closeCount == 0)
    }

    // A socket read doesn't end when its task is cancelled; closing the
    // link ends it, whichever way the read waits.
    @Test(
        "no answer in time closes the link and fails with noAnswer",
        arguments: [FakeLink.Waiting.cancellable, .ignoresCancellation]
    )
    func noAnswerInTime(waiting: FakeLink.Waiting) async {
        let link = FakeLink([], then: .staysOpen, waiting: waiting)
        let appLink = AppLink(link)

        await #expect(throws: CLIFailure.noAnswer) {
            try await AnswerLimit(timer: FakeSleeper(.immediate)).answer(from: appLink) {
                () throws(CLIFailure) in try await appLink.reply()
            }
        }
        #expect(link.closeCount == 1)
    }

    @Test("a failure in time is reported as itself")
    func failureInTime() async {
        let link = FakeLink([])
        let appLink = AppLink(link)

        await #expect(throws: CLIFailure.serverClosed) {
            try await AnswerLimit(timer: FakeSleeper(.never)).answer(from: appLink) {
                () throws(CLIFailure) in try await appLink.reply()
            }
        }
        #expect(link.closeCount == 0)
    }

    // The time runs out only once the request's send has started, so it
    // ends a send under way, not one that never began.
    @Test("a request still being sent when the time is up ends too")
    func heldSendEnds() async {
        let link = FakeLink([], then: .staysOpen, sending: .heldAfter(0))
        let appLink = AppLink(link)
        let timer = FakeSleeper(.stepped)
        let limit = AnswerLimit(timer: timer)
        let answering = Task {
            try await limit.answer(from: appLink) { () throws(CLIFailure) in
                try await appLink.windows()
            }
        }

        await link.waitForAttempted { $0 == [.listRequest(1)] }
        timer.advance()

        await #expect(throws: CLIFailure.noAnswer) {
            try await answering.value
        }
        #expect(link.attempted == [.listRequest(1)])
        #expect(link.sent.isEmpty)
    }
}
