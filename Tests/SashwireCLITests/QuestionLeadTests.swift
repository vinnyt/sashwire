import Testing

@testable import SashwireCLI

@Suite("Question leads")
struct QuestionLeadTests {
    // A microsecond in attoseconds, a `Duration`'s finest unit.
    private static let microsecond: Int64 = 1_000_000_000_000

    // Random, so not seeded: 1000 draws all below 15 ms, or all above
    // 5 ms, come about one time in 10^125.
    @Test("random leads are whole microseconds from 0 to 20 ms, spread over the range")
    func randomLeads() throws {
        let source = RandomQuestionLead()
        let leads = (0..<1000).map { _ in source.next() }
        let range = Duration.zero...Duration.milliseconds(20)

        #expect(leads.allSatisfy { range.contains($0) })
        #expect(leads.allSatisfy { $0.components.attoseconds.isMultiple(of: Self.microsecond) })
        #expect(try #require(leads.min()) < .milliseconds(5))
        #expect(try #require(leads.max()) > .milliseconds(15))
    }
}
