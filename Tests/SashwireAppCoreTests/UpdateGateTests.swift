import SashwireAppCore
import SashwireTestSupport
import Testing

// When a downloaded update may install: only while no CLI is connected.
// Where an action records whether the gate was idle when it ran, asking
// the gate from inside the action also shows it runs outside the lock.
@Suite("Update gate")
struct UpdateGateTests {
    @Test("an install asked for while idle runs at once")
    func idleInstallRunsAtOnce() {
        let gate = UpdateGate()
        let runs = WaitableList<Bool>()

        let timing = gate.install { runs.append(gate.isIdle()) }

        #expect(timing == .now)
        #expect(runs.elements == [true])
    }

    @Test(
        "an install asked for while a CLI is connected waits and runs once the count reaches zero"
    )
    func busyInstallWaitsForZero() {
        let gate = UpdateGate()
        let runs = WaitableList<Bool>()
        gate.sessionsChanged(to: 1)

        let timing = gate.install { runs.append(gate.isIdle()) }
        gate.sessionsChanged(to: 2)
        gate.sessionsChanged(to: 1)

        #expect(timing == .waiting)
        #expect(runs.elements.isEmpty)
        gate.sessionsChanged(to: 0)
        #expect(runs.elements == [true])
        gate.sessionsChanged(to: 1)
        gate.sessionsChanged(to: 0)
        #expect(runs.elements == [true])
    }

    @Test("a newer install replaces a waiting one")
    func newerInstallReplacesWaiting() {
        let gate = UpdateGate()
        let runs = WaitableList<String>()
        gate.sessionsChanged(to: 1)

        let older = gate.install { runs.append("older") }
        let newer = gate.install { runs.append("newer") }
        gate.sessionsChanged(to: 0)

        #expect([older, newer] == [.waiting, .waiting])
        #expect(runs.elements == ["newer"])
    }

    @Test("isIdle follows the count")
    func isIdleFollowsCount() {
        let gate = UpdateGate()
        var seen = [gate.isIdle()]

        for count in [1, 2, 0] {
            gate.sessionsChanged(to: count)
            seen.append(gate.isIdle())
        }

        #expect(seen == [true, false, false, true])
    }
}
