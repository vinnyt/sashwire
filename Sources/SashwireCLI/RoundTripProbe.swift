/// Paces the status questions the session asks the terminal, in pairs,
/// and times their answers. A pair is asked about a key sent to the app
/// within `keyFreshness`, while typing goes on; the next waits for
/// `interval` after an answer, or `timeout` without one:
///
///     key sent ── asked ── answered ── (interval since asked) ── may ask
///
/// so a terminal that never answers doesn't stop the timing for good.
/// Terminals answer in order, so each answer goes to the oldest question
/// still out. Question 1's answer is timed from when its write began;
/// question 2's, read right after it, gives how far apart the two
/// answers were read. A question out longer than `staleAfter` is taken
/// as lost, so a lost answer skews the readings only until then.
struct RoundTripProbe {
    /// How often a question may be asked at most.
    static let interval: Duration = .seconds(1)

    /// How long a question waits for its answer before another may be
    /// asked.
    static let timeout: Duration = .seconds(2)

    /// How long after a key went to the app a question may still be asked
    /// about it.
    static let keyFreshness: Duration = .milliseconds(500)

    /// Most questions kept waiting for answers; the oldest are forgotten
    /// first.
    static let maxQuestionsOut = 8

    /// How long a question is kept waiting for its answer before it is
    /// taken as lost.
    static let staleAfter: Duration = .seconds(5)

    /// How long after question 1's write began question 2 is written:
    /// less than the shortest wait of OpenSSH's keystroke clock, 18 ms.
    static let pairSpacing: Duration = .milliseconds(10)

    /// The longest wait before a pair.
    static let maxLead: Duration = .milliseconds(20)

    // When a pair's question 1 began to be written, and its answer was
    // read.
    private struct FirstAnswer {
        let startedAt: Duration
        let readAt: Duration
    }

    // When the last key went to the app, while no question has been asked
    // since.
    private var keySentAt: Duration?

    // When the last question was asked, if ever.
    private var askedAt: Duration?

    // Whether the last question is still unanswered.
    private var waiting = false

    // The questions not yet answered, oldest first.
    private var out: [AskedQuestion] = []

    // Question 1's answer, while it was the last answer read and nothing
    // was forgotten since: then the next question out is its question 2.
    private var firstAnswer: FirstAnswer?

    /// Notes a key sent to the app at `now`, a stopwatch reading.
    mutating func keySent(at now: Duration) {
        keySentAt = now
    }

    /// Whether a question may be asked at `now`.
    func mayAsk(at now: Duration) -> Bool {
        guard let keySentAt, now - keySentAt <= Self.keyFreshness else {
            return false
        }
        guard let askedAt else {
            return true
        }

        return now - askedAt >= (waiting ? Self.timeout : Self.interval)
    }

    /// Notes a question asked at `now`.
    mutating func asked(at now: Duration) {
        keySentAt = nil
        askedAt = now
        waiting = true
    }

    /// Notes the questions whose writes began, oldest first.
    mutating func wrote(_ questions: [AskedQuestion]) {
        out += questions
        if out.count > Self.maxQuestionsOut {
            out.removeFirst(out.count - Self.maxQuestionsOut)
            firstAnswer = nil
        }
    }

    /// What the answer to the oldest question out, read at `now`, shows:
    /// question 1's round trip; or for question 2, read right after its
    /// question 1's, the gaps. nil when no question is out, for a spoiled
    /// question 2, and for a question 2 whose question 1's answer wasn't
    /// the one read just before.
    mutating func answered(at now: Duration) -> ProbeReading? {
        waiting = false
        var previous = firstAnswer
        firstAnswer = nil
        while let oldest = out.first, now - oldest.startedAt > Self.staleAfter {
            out.removeFirst()
            previous = nil
        }
        guard !out.isEmpty else {
            return nil
        }

        let question = out.removeFirst()
        switch question.part {
        case .first:
            firstAnswer = FirstAnswer(startedAt: question.startedAt, readAt: now)
            return .roundTrip(now - question.startedAt)
        case .second:
            guard let previous else {
                return nil
            }

            return .pair(
                PairGap(
                    answers: now - previous.readAt,
                    questions: question.startedAt - previous.startedAt))
        case .spoiledSecond:
            return nil
        }
    }
}
