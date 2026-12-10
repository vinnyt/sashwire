import SashwireAppCore
import SashwireTestSupport
import Testing

// Sashwire asks for a background update check every 5 minutes itself:
// Sparkle's own scheduler waits an hour at least. A stepped sleeper
// stands in for the clock: each `advance()` is one interval passing.
@MainActor
@Suite("Update checker")
struct UpdateCheckerTests {
    @Test("the interval is 5 minutes")
    func intervalIsFiveMinutes() {
        #expect(UpdateChecker.checkInterval == .seconds(300))
    }

    @Test("no check before the first interval has passed")
    func noCheckBeforeInterval() async {
        let updates = FakeUpdateChecks(isAvailable: true)
        let sleeper = FakePollSleeper(.stepped)
        let checks = Task { await UpdateChecker(updates: updates, sleeper: sleeper).run() }

        await sleeper.waitForPark()

        #expect(sleeper.recorded == [UpdateChecker.checkInterval])
        #expect(updates.checkCount == 0)
        checks.cancel()
        await checks.value
    }

    @Test("a check after each interval")
    func checkAfterEachInterval() async {
        let updates = FakeUpdateChecks(isAvailable: true)
        let sleeper = FakePollSleeper(.stepped)
        let checks = Task { await UpdateChecker(updates: updates, sleeper: sleeper).run() }
        var seen: [Int] = []

        for _ in 1...3 {
            await sleeper.waitForPark()
            seen.append(updates.checkCount)
            sleeper.advance()
        }
        await sleeper.waitForPark()
        seen.append(updates.checkCount)

        #expect(seen == [0, 1, 2, 3])
        #expect(sleeper.recorded == Array(repeating: UpdateChecker.checkInterval, count: 4))
        checks.cancel()
        await checks.value
    }

    // A dev build has no feed; a release build can't check while an
    // update is under way.
    @Test("no check while updates are unavailable")
    func noCheckWhileUnavailable() async {
        let updates = FakeUpdateChecks(isAvailable: false)
        let sleeper = FakePollSleeper(.stepped)
        let checks = Task { await UpdateChecker(updates: updates, sleeper: sleeper).run() }

        await sleeper.waitForPark()
        sleeper.advance()
        await sleeper.waitForPark()
        sleeper.advance()
        await sleeper.waitForPark()
        let whileUnavailable = updates.checkCount
        updates.isAvailable = true
        sleeper.advance()
        await sleeper.waitForPark()

        #expect(whileUnavailable == 0)
        #expect(updates.checkCount == 1)
        checks.cancel()
        await checks.value
    }

    @Test("cancelling ends the loop during its wait, with no check")
    func cancelEndsLoop() async {
        let updates = FakeUpdateChecks(isAvailable: true)
        let sleeper = FakePollSleeper(.stepped)
        let checks = Task { await UpdateChecker(updates: updates, sleeper: sleeper).run() }
        await sleeper.waitForPark()

        checks.cancel()
        await checks.value

        #expect(sleeper.recorded == [UpdateChecker.checkInterval])
        #expect(updates.checkCount == 0)
    }

    // Retrying a failed wait at once could spin a CPU.
    @Test("a wait that fails ends the loop")
    func failedWaitEndsLoop() async {
        let updates = FakeUpdateChecks(isAvailable: true)
        let sleeper = FakePollSleeper(.failing)

        await UpdateChecker(updates: updates, sleeper: sleeper).run()

        #expect(sleeper.recorded == [UpdateChecker.checkInterval])
        #expect(updates.checkCount == 0)
    }
}
