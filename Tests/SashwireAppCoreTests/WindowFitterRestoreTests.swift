import SashwireCore
import SashwireTestSupport
import Synchronization
import Testing

@testable import SashwireAppCore

// Putting a fitted window back when the app is slow or ignores the first
// try: the restore tries again a few times, then logs that it couldn't.
// The fit itself always acts; the answers scripted after it are the
// restore's.
@Suite("Window fitter: putting the window back", .timeLimit(.minutes(1)))
struct WindowFitterRestoreTests {
    typealias Fit = WindowFitterTests

    // A fitted window whose restore answers `answers`, the fake's sleeper
    // and log, and the fitter.
    struct Rig {
        let resizer: FakeResizer
        let sleeper = FakePollSleeper(.immediate)
        let log = RecordingLog()
        let windows = FittedWindows()
        let fitter: WindowFitter

        init(restoreAnswers answers: [FakeResizer.Answer]) async {
            resizer = FakeResizer(window: Fit.original, answers: [.acts] + answers)
            fitter = Fit.fitter(resizer, windows: windows, sleeper: sleeper, log: log)
            await fitter.fit(to: Fit.pane)
            await resizer.waitForSets(1)
        }
    }

    @Test(
        "a restore the app doesn't answer, or ignores, is tried again after a wait",
        arguments: [FakeResizer.Answer.unanswered, .ignored])
    func triedAgain(first: FakeResizer.Answer) async {
        let rig = await Rig(restoreAnswers: [first])

        await rig.fitter.restore()

        #expect(rig.resizer.sets == [Fit.fitted, Fit.original, Fit.original])
        #expect(rig.resizer.frame == Fit.original)
        #expect(rig.sleeper.recorded == [WindowFitter.restoreWait])
        #expect(rig.log.events.isEmpty)
    }

    @Test("a restore that fails every try is logged by window number only")
    func everyTryFails() async {
        let tries = WindowFitter.restoreTries
        let rig = await Rig(restoreAnswers: Array(repeating: .unanswered, count: tries))

        await rig.fitter.restore()

        #expect(rig.resizer.sets == [Fit.fitted] + Array(repeating: Fit.original, count: tries))
        #expect(rig.resizer.frame == Fit.fitted)
        #expect(
            rig.sleeper.recorded == Array(repeating: WindowFitter.restoreWait, count: tries - 1))
        #expect(rig.log.events == [.windowNotPutBack(windowID: 42)])
    }

    // The window stays fitted after every try failed. The window's next
    // share fits it from there, but puts it back to the frame from before
    // the first fit.
    @Test("a window not put back goes back as it first was once its next share stops")
    func nextShareRestoresFirstFrame() async {
        let tries = WindowFitter.restoreTries
        let rig = await Rig(restoreAnswers: Array(repeating: .unanswered, count: tries))
        await rig.fitter.restore()
        let next = Fit.fitter(rig.resizer, windows: rig.windows)

        await next.fit(to: PixelSize(width: 1000, height: 580))
        await rig.resizer.waitForSets(tries + 2)
        await next.restore()

        #expect(rig.resizer.frame == Fit.original)
    }

    // A share whose capture ended stops itself, from a task it cancels.
    // The waits between tries hold there too.
    @Test("a restore called from a cancelled task still waits between tries")
    func cancelledCallerWaits() async {
        let resizer = FakeResizer(window: Fit.original, answers: [.acts, .unanswered])
        let sleeper = CancellationSeeingSleeper()
        let fitter = Fit.fitter(resizer, sleeper: sleeper)
        await fitter.fit(to: Fit.pane)
        await resizer.waitForSets(1)

        let restoring = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            await fitter.restore()
        }
        await restoring.value

        #expect(sleeper.cancelled == [false])
        #expect(resizer.frame == Fit.original)
    }

    @Test("a window gone while it is put back isn't tried again or logged")
    func goneNotTriedAgain() async {
        let rig = await Rig(restoreAnswers: [])
        rig.resizer.close()

        await rig.fitter.restore()

        #expect(rig.resizer.sets == [Fit.fitted, Fit.original])
        #expect(rig.sleeper.recorded.isEmpty)
        #expect(rig.log.events.isEmpty)
    }
}

// A sleeper that records, for each sleep, whether its task was cancelled,
// then ends as a clock's sleep would at once: throwing when cancelled.
private final class CancellationSeeingSleeper: PollSleeper {
    private let seen = Mutex<[Bool]>([])

    // For each sleep, in order, whether its task was cancelled.
    var cancelled: [Bool] {
        seen.withLock { $0 }
    }

    func sleep(for duration: Duration) async throws {
        seen.withLock { $0.append(Task.isCancelled) }
        try Task.checkCancellation()
    }
}
