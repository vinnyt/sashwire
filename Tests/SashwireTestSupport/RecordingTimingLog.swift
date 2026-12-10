import SashwireCLI

/// A `TimingLog` that keeps every summary, for tests to read and wait on.
public final class RecordingTimingLog: TimingLog {
    private let list = WaitableList<TimingSummary>()

    /// An empty log.
    public init() {}

    /// The summaries, in the order recorded.
    public var summaries: [TimingSummary] {
        list.elements
    }

    /// Keeps `summary`.
    public func record(_ summary: TimingSummary) {
        list.append(summary)
    }

    /// Returns once `count` summaries were recorded, or the task is
    /// cancelled.
    public func wait(count: Int) async {
        await list.wait { $0.count >= count }
    }
}
