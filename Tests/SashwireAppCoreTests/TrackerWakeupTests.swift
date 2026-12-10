import SashwireAppCore
import Testing

@Suite("Tracker wakeup", .timeLimit(.minutes(1)))
struct TrackerWakeupTests {
    @Test("a signal sent while no one waits wakes the next wait at once")
    func pendingSignalWakesNextWait() async {
        let wakeup = TrackerWakeup()

        wakeup.signal()
        await wakeup.wait()
    }

    @Test("a signal wakes a waiting task")
    func signalWakesWaiter() async {
        let wakeup = TrackerWakeup()
        let waiting = Task { await wakeup.wait() }

        // A signal sent before the task waits is kept for it, so either
        // order wakes it.
        wakeup.signal()
        await waiting.value
    }

    @Test("cancelling a waiting task ends its wait without a signal")
    func cancelEndsWait() async {
        let wakeup = TrackerWakeup()
        let waiting = Task { await wakeup.wait() }

        waiting.cancel()
        await waiting.value
    }

    @Test("a wait in a cancelled task returns at once and leaves a signal for later")
    func cancelledWaitKeepsSignal() async {
        let wakeup = TrackerWakeup()
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            await wakeup.wait()
        }
        await cancelled.value

        wakeup.signal()
        await wakeup.wait()
    }
}
