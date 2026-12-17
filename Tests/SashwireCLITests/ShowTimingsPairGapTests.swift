import Foundation
import SashwireCore
import Testing

@testable import SashwireCLI

// The gap between a pair's answers has its own part in the timing line,
// after the round trips. Its own file: ShowTimingsTests is at its type
// body limit.
@Suite("Show timings: pair gaps")
struct ShowTimingsPairGapTests {
    private static let noCounts = InboxCounts(replaced: 0, skippedByApp: 0)

    @Test("pair gaps add their own part, after the round trips")
    func pairGaps() throws {
        var timings = ShowTimings(start: .zero)
        timings.roundTrip(.milliseconds(20))
        timings.pairGap(.milliseconds(9))
        timings.pairGap(.milliseconds(21))

        let summary = try #require(timings.finalSummary(at: .seconds(1), counts: Self.noCounts))

        #expect(
            summary.line.hasSuffix(
                "; terminal round trips min 20 ms, avg 20 ms, max 20 ms; "
                    + "answer pair gaps min 9 ms, max 21 ms"))
    }

    @Test("with no pair gaps, the line has no such part")
    func noPairGaps() throws {
        var timings = ShowTimings(start: .zero)
        timings.roundTrip(.milliseconds(20))

        let summary = try #require(timings.finalSummary(at: .seconds(1), counts: Self.noCounts))

        #expect(!summary.line.contains("answer pair"))
    }

    @Test("pair gaps alone make a summary")
    func pairGapsAlone() throws {
        var timings = ShowTimings(start: .zero)
        timings.pairGap(.zero)

        let summary = try #require(timings.finalSummary(at: .seconds(1), counts: Self.noCounts))

        #expect(summary.pairGaps.samples == 1)
        #expect(summary.line.hasSuffix("; answer pair gaps min 0 ms, max 0 ms"))
    }
}
