// The status questions the session asks the terminal go in pairs (see
// `FrameOutput.askPair(_:lead:holding:)`): question 2 is written
// `RoundTripProbe.pairSpacing` after question 1's write began. How far
// apart their answers are read shows whether the SSH client holds what
// the terminal sends to a clock of its own.

/// Which question of a pair a status question is.
enum PairPart: Equatable, Sendable {
    /// Question 1, whose answer gives the round trip.
    case first

    /// Question 2.
    case second

    /// Question 2, after a frame's write began between question 1's and
    /// its own: its answer may have waited behind the frame, so the pair
    /// times nothing.
    case spoiledSecond
}

/// A status question whose write began: which of its pair it is, and
/// when (a stopwatch reading).
struct AskedQuestion: Equatable, Sendable {
    let part: PairPart
    let startedAt: Duration
}

/// How far apart a pair's answers were read, and its questions written.
struct PairGap: Equatable, Sendable {
    /// Questions this far apart, or more, say nothing about holding.
    static let lateQuestions: Duration = .milliseconds(12)

    /// From the read of question 1's answer to the read of question 2's;
    /// zero when one read held both.
    let answers: Duration

    /// From the start of question 1's write to the start of question 2's.
    let questions: Duration
}

/// What an answer to a status question shows.
enum ProbeReading: Equatable, Sendable {
    /// Question 1's round trip: from its write's start to its answer's
    /// read.
    case roundTrip(Duration)

    /// Question 2's answer, read right after question 1's.
    case pair(PairGap)
}
