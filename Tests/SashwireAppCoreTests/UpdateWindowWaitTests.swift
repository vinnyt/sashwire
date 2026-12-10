import Foundation
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

private let now = Date(timeIntervalSince1970: 1_000_000)
private let hour = 3_600.0

// A scheduled update's window comes forward only after 10 seconds with no
// keyboard or mouse input, so a stray Return can't install it. A stepped
// sleeper stands in for the clock: each `advance()` is one poll passing.
@MainActor
@Suite("Update window wait")
struct UpdateWindowWaitTests {
    let memory = FakeUpdateReminderMemory()
    let idle = FakeIdleTime()
    let sleeper = FakePollSleeper(.stepped)
    let wait: UpdateWindowWait

    init() {
        wait = UpdateWindowWait(
            prompts: UpdatePrompts(memory: memory, now: { now }), idle: idle, sleeper: sleeper)
    }

    @Test("it waits for 10 seconds without input, checking every 2")
    func constants() {
        #expect(UpdateWindowWait.idleThreshold == .seconds(10))
        #expect(UpdateWindowWait.idlePollInterval == .seconds(2))
    }

    @Test(
        "the window comes forward now only after 10 seconds without input",
        arguments: [(0.0, false), (9.9, false), (10.0, true), (60.0, true)])
    func showsNow(idleSeconds: Double, shows: Bool) {
        idle.set(seconds: idleSeconds)

        #expect(wait.showsNow("0.2.1") == shows)
    }

    @Test("a version Remind Me Later holds back never comes forward, even when idle")
    func heldBack() {
        memory.remember(PutOffUpdate(version: "0.2.1", date: now - hour))
        idle.set(seconds: 60)

        #expect(!wait.showsNow("0.2.1"))
        #expect(wait.showsNow("0.2.2"))
    }

    @Test("a wait polls while the person is typing, then shows once")
    func showsOnce() async {
        var shown = 0
        idle.set(seconds: 1)
        wait.start("0.2.1") { shown += 1 }
        let watching = wait.watching

        await sleeper.waitForPark()
        sleeper.advance()
        await sleeper.waitForPark()
        let whileTyping = shown
        idle.set(seconds: 10)
        sleeper.advance()
        await watching?.value

        #expect(whileTyping == 0)
        #expect(shown == 1)
        #expect(sleeper.recorded == [.seconds(2), .seconds(2)])
    }

    @Test("a wait stays quiet through the quiet period, then shows once idle")
    func waitsOutQuietPeriod() async {
        var shown = 0
        memory.remember(PutOffUpdate(version: "0.2.1", date: now - hour))
        idle.set(seconds: 60)
        wait.start("0.2.1") { shown += 1 }
        let watching = wait.watching

        await sleeper.waitForPark()
        sleeper.advance()
        await sleeper.waitForPark()
        let whileHeld = shown
        memory.remember(PutOffUpdate(version: "0.2.1", date: now - 25 * hour))
        sleeper.advance()
        await watching?.value

        #expect(whileHeld == 0)
        #expect(shown == 1)
    }

    @Test("stopping ends a wait, with no show")
    func stopEnds() async {
        var shown = 0
        wait.start("0.2.1") { shown += 1 }
        let watching = wait.watching
        await sleeper.waitForPark()

        wait.stop()
        await watching?.value

        #expect(shown == 0)
        #expect(sleeper.recorded == [.seconds(2)])
        #expect(wait.watching == nil)
    }

    // The session ended (Sparkle's `WillFinishUpdateSession`) just as a
    // poll found the person idle: the window must not come forward.
    @Test("a wait stopped as its poll ends never shows")
    func stopAfterPoll() async {
        var shown = 0
        wait.start("0.2.1") { shown += 1 }
        let watching = wait.watching
        await sleeper.waitForPark()
        idle.set(seconds: 60)

        sleeper.advance()
        wait.stop()
        await watching?.value

        #expect(shown == 0)
    }

    @Test("a new wait ends the one under way: only the new one shows")
    func newWaitReplaces() async {
        var first = 0
        var second = 0
        wait.start("0.2.1") { first += 1 }
        let firstWatch = wait.watching
        await sleeper.waitForPark()

        wait.start("0.2.2") { second += 1 }
        let secondWatch = wait.watching
        await firstWatch?.value
        await sleeper.waitForParks(2)
        idle.set(seconds: 60)
        sleeper.advance()
        await secondWatch?.value

        #expect(first == 0)
        #expect(second == 1)
    }

    // Retrying a failed poll at once could spin a CPU.
    @Test("a poll that fails ends the wait, with no show")
    func failedPollEnds() async {
        let failing = FakePollSleeper(.failing)
        let wait = UpdateWindowWait(
            prompts: UpdatePrompts(memory: memory, now: { now }), idle: idle, sleeper: failing)
        var shown = 0
        idle.set(seconds: 60)

        wait.start("0.2.1") { shown += 1 }
        await wait.watching?.value

        #expect(shown == 0)
        #expect(failing.recorded == [.seconds(2)])
    }
}
