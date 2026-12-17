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
        probe.wrote([first(writtenAt)])
        return probe
    }

    // A pair's first question, whose write began at `startedAt`.
    private static func first(_ startedAt: Duration) -> AskedQuestion {
        AskedQuestion(part: .first, startedAt: startedAt)
    }

    // A pair's second question, whose write began at `startedAt`.
    private static func second(_ startedAt: Duration) -> AskedQuestion {
        AskedQuestion(part: .second, startedAt: startedAt)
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

        #expect(probe.answered(at: .milliseconds(123)) == .roundTrip(.milliseconds(23)))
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
        probe.wrote([Self.first(RoundTripProbe.timeout)])
        let late = RoundTripProbe.timeout + .milliseconds(500)

        #expect(probe.answered(at: late) == .roundTrip(late))
        #expect(probe.answered(at: late + .milliseconds(20)) == .roundTrip(.milliseconds(520)))
    }

    // A lost answer mustn't skew the round trips for the rest of the
    // session.
    @Test("questions out longer than staleAfter are forgotten before an answer is timed")
    func staleQuestionsForgotten() {
        var probe = Self.askedOnce()
        let later = RoundTripProbe.staleAfter + .milliseconds(1)
        probe.wrote([Self.first(later)])

        #expect(probe.answered(at: later + .milliseconds(20)) == .roundTrip(.milliseconds(20)))
    }

    @Test("the oldest questions are forgotten beyond the most kept")
    func boundedQuestions() {
        var probe = RoundTripProbe()
        let count = RoundTripProbe.maxQuestionsOut + 1
        probe.wrote((0..<count).map { Self.first(.milliseconds($0)) })

        #expect(probe.answered(at: .milliseconds(100)) == .roundTrip(.milliseconds(99)))
    }

    @Test("a pair's answers give the first's round trip, then the gaps")
    func pairGaps() {
        var probe = RoundTripProbe()
        probe.wrote([Self.first(.zero), Self.second(.milliseconds(10))])

        #expect(probe.answered(at: .milliseconds(25)) == .roundTrip(.milliseconds(25)))
        #expect(
            probe.answered(at: .milliseconds(45))
                == .pair(PairGap(answers: .milliseconds(20), questions: .milliseconds(10))))
    }

    @Test("both answers in one read give a zero gap")
    func oneRead() {
        var probe = RoundTripProbe()
        probe.wrote([Self.first(.zero), Self.second(.milliseconds(10))])
        _ = probe.answered(at: .milliseconds(25))

        #expect(
            probe.answered(at: .milliseconds(25))
                == .pair(PairGap(answers: .zero, questions: .milliseconds(10))))
    }

    // A frame's write began between the first pair's questions.
    @Test("a spoiled pair gives its round trip and no gap; the next pair counts")
    func spoiledPair() {
        var probe = RoundTripProbe()
        probe.wrote([
            Self.first(.zero), AskedQuestion(part: .spoiledSecond, startedAt: .milliseconds(10)),
            Self.first(.seconds(1)), Self.second(.milliseconds(1010)),
        ])

        #expect(probe.answered(at: .milliseconds(25)) == .roundTrip(.milliseconds(25)))
        #expect(probe.answered(at: .milliseconds(45)) == nil)
        #expect(probe.answered(at: .milliseconds(1020)) == .roundTrip(.milliseconds(20)))
        #expect(
            probe.answered(at: .milliseconds(1040))
                == .pair(PairGap(answers: .milliseconds(20), questions: .milliseconds(10))))
    }

    // The answer just before was another pair's first's: the second's own
    // first went unanswered for `staleAfter` and was forgotten.
    @Test("a second whose first went stale gives no gap")
    func staleFirst() {
        var probe = Self.askedOnce()
        _ = probe.answered(at: .milliseconds(20))
        probe.wrote([Self.first(.milliseconds(100)), Self.second(.milliseconds(110))])

        let read = RoundTripProbe.staleAfter + .milliseconds(105)
        #expect(probe.answered(at: read) == nil)
    }

    // As above, with the second's first forgotten beyond the most kept.
    @Test("a second whose first was forgotten beyond the most kept gives no gap")
    func droppedFirst() {
        var probe = Self.askedOnce()
        _ = probe.answered(at: .milliseconds(20))
        let rest = (0..<(RoundTripProbe.maxQuestionsOut - 1)).map {
            Self.first(.milliseconds(50 + $0))
        }
        probe.wrote([Self.first(.milliseconds(30)), Self.second(.milliseconds(40))] + rest)

        #expect(probe.answered(at: .milliseconds(60)) == nil)
    }
}
