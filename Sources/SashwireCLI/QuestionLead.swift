/// Leads drawn at random: whole microseconds, uniform from zero to
/// `RoundTripProbe.maxLead`, both included, from the system's random
/// generator. A pair asked in the key's own loop turn would land at the
/// same point of the SSH client's clock each time on a steady link; a
/// random lead spreads the pairs over it.
public struct RandomQuestionLead: QuestionLead {
    // `RoundTripProbe.maxLead` in microseconds.
    private static let maxMicroseconds = Int(RoundTripProbe.maxLead / .microseconds(1))

    /// A source of random leads.
    public init() {}

    /// A lead from zero to 20 ms.
    public func next() -> Duration {
        .microseconds(Int.random(in: 0...Self.maxMicroseconds))
    }
}
