import SashwireCLI

/// A `QuestionLead` that always gives the same lead, so a test knows how
/// long a pair of status questions waits.
public struct FixedQuestionLead: QuestionLead {
    private let lead: Duration

    /// A source that always gives `lead`.
    public init(_ lead: Duration) {
        self.lead = lead
    }

    /// The lead given at creation.
    public func next() -> Duration {
        lead
    }
}
