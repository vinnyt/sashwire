import Foundation
import Testing

@testable import SashwireAppCore

private let now = Date(timeIntervalSince1970: 1_000_000)
private let hour = 3_600.0

// When a found update shows Sparkle's window, given what Remind Me Later
// put off and when.
@Suite("Update reminder")
struct UpdateReminderTests {
    @Test("a check from the menu always shows")
    func fromMenu() {
        let putOff = PutOffUpdate(version: "0.2.1", date: now)

        #expect(UpdateReminder.shows(found: "0.2.1", check: .fromMenu, putOff: putOff, now: now))
    }

    @Test("a background check shows when nothing was put off")
    func nothingPutOff() {
        #expect(UpdateReminder.shows(found: "0.2.1", check: .background, putOff: nil, now: now))
    }

    @Test(
        "the version put off stays quiet for 24 hours",
        arguments: [(23.0, false), (24, true), (25, true)]
    )
    func quietPeriod(hoursAgo: Double, shows: Bool) {
        let putOff = PutOffUpdate(version: "0.2.1", date: now - hoursAgo * hour)

        let shown = UpdateReminder.shows(
            found: "0.2.1", check: .background, putOff: putOff, now: now)

        #expect(shown == shows)
    }

    // 0.10.0 sorts before 0.9.0 as text: a newer version shows however
    // its text sorts.
    @Test(
        "a newer version than the one put off shows at once",
        arguments: [("0.2.1", "0.2.2"), ("0.9.0", "0.10.0")]
    )
    func newer(putOffVersion: String, found: String) {
        let putOff = PutOffUpdate(version: putOffVersion, date: now - hour)

        #expect(UpdateReminder.shows(found: found, check: .background, putOff: putOff, now: now))
    }

    @Test("the same version stays quiet")
    func sameVersion() {
        let putOff = PutOffUpdate(version: "0.2.1", date: now - hour)

        #expect(
            !UpdateReminder.shows(found: "0.2.1", check: .background, putOff: putOff, now: now))
    }

    // The clock was set back after Remind Me Later: the record can't say
    // how long ago that was.
    @Test("a record dated in the future doesn't hold")
    func futureRecord() {
        let putOff = PutOffUpdate(version: "0.2.1", date: now + 2 * hour)

        #expect(UpdateReminder.shows(found: "0.2.1", check: .background, putOff: putOff, now: now))
    }

    @Test(
        "odd version text: the same text stays quiet, different text shows",
        arguments: [("abc", "abc", false), ("abc", "0.2.1", true), ("0.2.1", "0.2.1-dev", true)]
    )
    func oddVersionText(putOffVersion: String, found: String, shows: Bool) {
        let putOff = PutOffUpdate(version: putOffVersion, date: now - hour)

        let shown = UpdateReminder.shows(
            found: found, check: .background, putOff: putOff, now: now)

        #expect(shown == shows)
    }
}
