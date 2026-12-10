import Foundation
import Testing

@testable import SashwireCLI

@Suite("Round-trip probe")
struct RoundTripProbeTests {
    // A probe that has asked once, at 0, about a key sent at 0, and whose
    // question's write began at `writtenAt`.
    private static func askedOnce(writtenAt: Duration = .zero) -> RoundTripProbe {
        var probe = RoundTripProbe()
        probe.keySent(at: .zero)
        probe.asked(at: .zero)
        probe.wrote([writtenAt])
        return probe
    }

    @Test("nothing is asked until a key goes to the app")
    func noKeyNoQuestion() {
        #expect(!RoundTripProbe().mayAsk(at: .zero))
    }

    @Test("a key may be asked about at once")
    func firstQuestion() {
        var probe = RoundTripProbe()
        probe.keySent(at: .zero)

        #expect(probe.mayAsk(at: .zero))
    }

    // The SSH client holds what is typed only while typing goes on.
    @Test("a key is asked about only while it is fresh")
    func freshKeysOnly() {
        var probe = RoundTripProbe()
        probe.keySent(at: .zero)

        #expect(probe.mayAsk(at: RoundTripProbe.keyFreshness))
        #expect(!probe.mayAsk(at: RoundTripProbe.keyFreshness + .milliseconds(1)))
    }

    @Test("a key is asked about once")
    func oncePerKey() {
        var probe = Self.askedOnce()
        _ = probe.answered(at: .milliseconds(20))

        #expect(!probe.mayAsk(at: RoundTripProbe.interval))
    }

    @Test("an answer gives the time since its question's write began")
    func answerTimed() {
        var probe = Self.askedOnce(writtenAt: .milliseconds(100))

        #expect(probe.answered(at: .milliseconds(123)) == .milliseconds(23))
    }

    @Test("an answer to no question is ignored")
    func strayAnswer() {
        var probe = Self.askedOnce()
        _ = probe.answered(at: .milliseconds(5))

        #expect(probe.answered(at: .milliseconds(6)) == nil)
    }

    @Test("one question is out at a time")
    func oneOut() {
        var probe = Self.askedOnce()
        probe.keySent(at: RoundTripProbe.interval)

        #expect(!probe.mayAsk(at: RoundTripProbe.interval))
    }

    @Test("after an answer, the next question waits for the interval")
    func interval() {
        var probe = Self.askedOnce()
        _ = probe.answered(at: .milliseconds(20))
        probe.keySent(at: RoundTripProbe.interval - .milliseconds(1))

        #expect(!probe.mayAsk(at: RoundTripProbe.interval - .milliseconds(1)))
        #expect(probe.mayAsk(at: RoundTripProbe.interval))
    }

    // A terminal that never answers mustn't stop the timing for good.
    @Test("a question unanswered for the timeout is given up")
    func timeout() {
        var probe = Self.askedOnce()
        probe.keySent(at: RoundTripProbe.timeout - .milliseconds(1))

        #expect(!probe.mayAsk(at: RoundTripProbe.timeout - .milliseconds(1)))
        #expect(probe.mayAsk(at: RoundTripProbe.timeout))
    }

    // Terminals answer in order, so a slow answer belongs to the oldest
    // question still out, not to the one asked after it was given up.
    @Test("a late answer is timed from its own question")
    func lateAnswer() {
        var probe = Self.askedOnce()
        probe.keySent(at: RoundTripProbe.timeout)
        probe.asked(at: RoundTripProbe.timeout)
        probe.wrote([RoundTripProbe.timeout])
        let late = RoundTripProbe.timeout + .milliseconds(500)

        #expect(probe.answered(at: late) == late)
        #expect(probe.answered(at: late + .milliseconds(20)) == .milliseconds(520))
    }

    // A lost answer mustn't skew the round trips for the rest of the
    // session.
    @Test("questions out longer than staleAfter are forgotten before an answer is timed")
    func staleQuestionsForgotten() {
        var probe = Self.askedOnce()
        let later = RoundTripProbe.staleAfter + .milliseconds(1)
        probe.wrote([later])

        #expect(probe.answered(at: later + .milliseconds(20)) == .milliseconds(20))
    }

    @Test("the oldest questions are forgotten beyond the most kept")
    func boundedQuestions() {
        var probe = RoundTripProbe()
        let count = RoundTripProbe.maxQuestionsOut + 1
        probe.wrote((0..<count).map { .milliseconds($0) })

        #expect(probe.answered(at: .milliseconds(100)) == .milliseconds(99))
    }
}
