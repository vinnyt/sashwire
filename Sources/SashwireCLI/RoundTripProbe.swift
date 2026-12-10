/// Paces the status questions the session asks the terminal and times
/// their answers. A question is asked about a key sent to the app within
/// `keyFreshness`, while typing goes on; the next waits for `interval`
/// after an answer, or `timeout` without one:
///
///     key sent ── asked ── answered ── (interval since asked) ── may ask
///
/// so a terminal that never answers doesn't stop the timing for good.
/// Terminals answer in order, so each answer is timed from the oldest
/// question still out, from when its write began; a question out longer
/// than `staleAfter` is taken as lost, so a lost answer skews the round
/// trips only until then.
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

    // When the last key went to the app, while no question has been asked
    // since.
    private var keySentAt: Duration?

    // When the last question was asked, if ever.
    private var askedAt: Duration?

    // Whether the last question is still unanswered.
    private var waiting = false

    // When the writes of questions not yet answered began, oldest first.
    private var out: [Duration] = []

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

    /// Notes when the writes of questions began, oldest first.
    mutating func wrote(_ starts: [Duration]) {
        out += starts
        if out.count > Self.maxQuestionsOut {
            out.removeFirst(out.count - Self.maxQuestionsOut)
        }
    }

    /// The round trip of the oldest question out, ended by an answer read
    /// at `now`, or nil when no question is out.
    mutating func answered(at now: Duration) -> Duration? {
        waiting = false
        while let oldest = out.first, now - oldest > Self.staleAfter {
            out.removeFirst()
        }
        guard !out.isEmpty else {
            return nil
        }

        return now - out.removeFirst()
    }
}
