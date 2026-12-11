import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

// A shared window fitted to its pane, and put back. The display is 2×,
// and windows go in (0, 25, 1440, 815) on it (`PaneFitTests.display`).
// The window starts 600 × 400 points at (100, 100); an 800 × 460 pane
// fits a window of 400 × 230 points.
@Suite("Window fitter", .timeLimit(.minutes(1)))
struct WindowFitterTests {
    typealias Fixtures = AppCoreFixtures

    static let target = FocusTarget(pid: 100, windowID: 42)
    static let original = Fixtures.rect(100, 100, 600, 400)
    static let pane = PixelSize(width: 800, height: 460)
    static let fitted = Fixtures.rect(100, 100, 400, 230)

    // A fitter of window 42 through `resizer`; fitters of one window share
    // `windows`, as a server's sessions do. It waits between tries to put
    // the window back with `sleeper`, and logs to `log`.
    static func fitter(
        _ resizer: FakeResizer, wakeup: TrackerWakeup = TrackerWakeup(),
        windows: FittedWindows = FittedWindows(),
        sleeper: any PollSleeper = FakePollSleeper(.immediate), log: RecordingLog = RecordingLog()
    ) -> WindowFitter {
        let dependencies = FitDependencies(
            resizer: resizer, windows: windows, sleeper: sleeper, log: log)
        return WindowFitter(
            target: target, display: PaneFitTests.display, wakeup: wakeup, using: dependencies)
    }

    // MARK: - Fitting

    @Test("a fit gives the shared window the pane's pixels, where it is")
    func fitsToPane() async {
        let resizer = FakeResizer(window: Self.original)
        let fitter = Self.fitter(resizer)

        await fitter.fit(to: Self.pane)
        await resizer.waitForSets(1)

        #expect(resizer.sets == [Self.fitted])
        #expect(resizer.frame == Self.fitted)
        #expect(resizer.targets == [Self.target, Self.target])
    }

    @Test("once the window has its new frame, the share's tracker is woken")
    func fitWakesTracker() async {
        let resizer = FakeResizer(window: Self.original)
        let wakeup = TrackerWakeup()
        let fitter = Self.fitter(resizer, wakeup: wakeup)

        await fitter.fit(to: Self.pane)
        await wakeup.wait()

        #expect(resizer.frame == Self.fitted)
    }

    @Test("a window the app holds to its maximum size keeps it, where it was put")
    func heldToMaximum() async {
        let resizer = FakeResizer(
            window: Self.original, maximum: Size(width: 300, height: 200))
        let wakeup = TrackerWakeup()
        let fitter = Self.fitter(resizer, wakeup: wakeup)

        await fitter.fit(to: Self.pane)
        await wakeup.wait()

        #expect(resizer.sets == [Self.fitted])
        #expect(resizer.frame == Fixtures.rect(100, 100, 300, 200))
    }

    // The window starts at its minimum, 600 × 400 points at (1000, 500),
    // reaching 160 points past the right edge and 60 below the visible
    // frame. Held to that size, the fitted window would too. Moving it in
    // sets its position only, so an app that applies a size late keeps
    // the one it was given.
    @Test("a window the app holds to a minimum size that no longer fits is moved in")
    func heldToMinimum() async {
        let resizer = FakeResizer(
            window: Fixtures.rect(1000, 500, 600, 400), minimum: Size(width: 600, height: 400))
        let wakeup = TrackerWakeup()
        let fitter = Self.fitter(resizer, wakeup: wakeup)

        await fitter.fit(to: Self.pane)
        await wakeup.wait()

        #expect(resizer.sets == [Fixtures.rect(1000, 500, 400, 230)])
        #expect(resizer.moves == [Point(x: 840, y: 440)])
        #expect(resizer.frame == Fixtures.rect(840, 440, 600, 400))
    }

    // Each test below waits until the fit has read the window and given
    // up on it, which it logs, so a restore can't end the fit first. The
    // next fit then doesn't even read the window.
    @Test("a window whose size can't be set is never moved, resized or put back")
    func fixedSize() async {
        let resizer = FakeResizer(window: Self.original, sizing: .fixed)
        let log = RecordingLog()
        let fitter = Self.fitter(resizer, log: log)

        await fitter.fit(to: Self.pane)
        await log.wait(for: .windowKeptSize(windowID: 42))
        await fitter.fit(to: PixelSize(width: 1000, height: 580))
        await fitter.restore()

        #expect(resizer.targets.count == 1)
        #expect(resizer.sets.isEmpty)
        #expect(resizer.frame == Self.original)
    }

    @Test("a window in full screen is never moved, resized or put back")
    func fullScreen() async {
        let resizer = FakeResizer(window: Self.original, isFullScreen: true)
        let log = RecordingLog()
        let fitter = Self.fitter(resizer, log: log)

        await fitter.fit(to: Self.pane)
        await log.wait(for: .windowKeptSize(windowID: 42))
        await fitter.fit(to: PixelSize(width: 1000, height: 580))
        await fitter.restore()

        #expect(resizer.targets.count == 1)
        #expect(resizer.sets.isEmpty)
        #expect(resizer.moves.isEmpty)
    }

    // The first read can't tell whether the window's size can be set, as
    // when its app is slow to answer; the next fit asks again.
    @Test("a window whose sizing Accessibility can't tell is fitted when it can")
    func unknownSizingAskedAgain() async {
        let resizer = FakeResizer(window: Self.original, sizings: [.unknown], reads: .held)
        let fitter = Self.fitter(resizer)
        await fitter.fit(to: Self.pane)
        await resizer.readGate.waitForArrivals(1)
        resizer.readGate.releaseOne()

        await fitter.fit(to: Self.pane)
        await resizer.readGate.waitForArrivals(2)
        resizer.readGate.release()
        await resizer.waitForSets(1)

        #expect(resizer.sets == [Self.fitted])
    }

    @Test("a window that can't be found is left alone")
    func windowNotFound() async {
        let resizer = FakeResizer()
        let fitter = Self.fitter(resizer)

        await fitter.fit(to: Self.pane)
        await fitter.restore()

        #expect(resizer.sets.isEmpty)
    }

    @Test("a window that already has the pane's size is left where it is")
    func alreadyFits() async {
        let resizer = FakeResizer(window: Self.fitted)
        let fitter = Self.fitter(resizer)

        await fitter.fit(to: Self.pane)
        await fitter.restore()

        #expect(resizer.sets.isEmpty)
    }

    @Test("a burst of fits while one runs ends with the newest pane, skipping the rest")
    func burstCoalesced() async {
        let resizer = FakeResizer(window: Self.original, sets: .held)
        let fitter = Self.fitter(resizer)

        await fitter.fit(to: Self.pane)
        await resizer.setGate.waitForArrivals(1)
        await fitter.fit(to: PixelSize(width: 1000, height: 580))
        await fitter.fit(to: PixelSize(width: 1200, height: 700))
        resizer.setGate.release()
        await resizer.waitForSets(2)
        await fitter.restore()

        #expect(
            resizer.sets == [Self.fitted, Fixtures.rect(100, 100, 600, 350), Self.original])
    }

    // MARK: - Restoring

    @Test("restoring puts the window back where and as large as it was")
    func restores() async {
        let resizer = FakeResizer(window: Self.original)
        let fitter = Self.fitter(resizer)
        await fitter.fit(to: Self.pane)
        await resizer.waitForSets(1)

        await fitter.restore()

        #expect(resizer.sets == [Self.fitted, Self.original])
        #expect(resizer.frame == Self.original)
    }

    @Test("restoring puts the window back even after it was moved by hand")
    func restoresAfterHandMove() async {
        let resizer = FakeResizer(window: Self.original)
        let fitter = Self.fitter(resizer)
        await fitter.fit(to: Self.pane)
        await resizer.waitForSets(1)
        resizer.moveByHand(to: Fixtures.rect(500, 300, 700, 500))

        await fitter.restore()

        #expect(resizer.frame == Self.original)
    }

    @Test("restoring a window that closed meanwhile does nothing more")
    func closedWindow() async {
        let resizer = FakeResizer(window: Self.original)
        let fitter = Self.fitter(resizer)
        await fitter.fit(to: Self.pane)
        await resizer.waitForSets(1)
        resizer.close()

        await fitter.restore()

        #expect(resizer.frame == nil)
    }

    @Test("a restore while a fit runs puts the window back once the fit is done")
    func restoreAfterRunningFit() async {
        let resizer = FakeResizer(
            window: Fixtures.rect(1000, 500, 600, 400), minimum: Size(width: 600, height: 400),
            sets: .held)
        let fitter = Self.fitter(resizer)
        await fitter.fit(to: Self.pane)
        await resizer.setGate.waitForArrivals(1)

        async let restored: Void = fitter.restore()
        resizer.setGate.release()
        await restored

        #expect(
            resizer.sets == [
                Fixtures.rect(1000, 500, 400, 230), Fixtures.rect(1000, 500, 600, 400),
            ])
        #expect(resizer.frame == Fixtures.rect(1000, 500, 600, 400))
    }

    // MARK: - Ending

    @Test("a fit whose read answers once fitting has ended changes nothing")
    func endedDuringRead() async {
        let resizer = FakeResizer(window: Self.original, reads: .held)
        let fitter = Self.fitter(resizer)
        await fitter.fit(to: Self.pane)
        await resizer.readGate.waitForArrivals(1)

        await fitter.end()
        resizer.readGate.release()
        await fitter.restore()

        #expect(resizer.sets.isEmpty)
        #expect(resizer.frame == Self.original)
    }

    @Test("a window held to its minimum isn't moved in once fitting has ended")
    func endedBeforeMoveIn() async {
        let resizer = FakeResizer(
            window: Fixtures.rect(1000, 500, 600, 400), minimum: Size(width: 600, height: 400),
            sets: .held)
        let fitter = Self.fitter(resizer)
        await fitter.fit(to: Self.pane)
        await resizer.setGate.waitForArrivals(1)

        await fitter.end()
        resizer.setGate.release()
        await fitter.restore()

        #expect(resizer.moves.isEmpty)
        #expect(resizer.frame == Fixtures.rect(1000, 500, 600, 400))
    }

    @Test("once restored, the window is fitted no more and put back only once")
    func nothingAfterRestore() async {
        let resizer = FakeResizer(window: Self.original)
        let fitter = Self.fitter(resizer)
        await fitter.fit(to: Self.pane)
        await resizer.waitForSets(1)
        await fitter.restore()

        await fitter.fit(to: PixelSize(width: 1000, height: 580))
        await fitter.restore()

        #expect(resizer.sets == [Self.fitted, Self.original])
    }
}
