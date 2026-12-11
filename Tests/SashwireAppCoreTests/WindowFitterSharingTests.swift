import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

// Two shares of one window, as two sessions of the app make: one CLI
// still connected while the same person shows the window from another.
@Suite("Window fitter: two shares of one window", .timeLimit(.minutes(1)))
struct WindowFitterSharingTests {
    typealias Fixtures = AppCoreFixtures
    typealias Fit = WindowFitterTests

    static let otherPane = PixelSize(width: 1000, height: 580)
    static let fittedToOther = Fixtures.rect(100, 100, 500, 290)

    // Fitters of window 42 for two shares, sharing one record, as a
    // server's sessions do.
    static func fitters(_ resizer: FakeResizer) -> (first: WindowFitter, second: WindowFitter) {
        let windows = FittedWindows()
        return (
            Fit.fitter(resizer, windows: windows), Fit.fitter(resizer, windows: windows)
        )
    }

    @Test("only the first share fits the window, so their panes don't fight over it")
    func secondDoesNotFit() async {
        let resizer = FakeResizer(window: Fit.original)
        let (first, second) = Self.fitters(resizer)
        await first.fit(to: Fit.pane)
        await resizer.waitForSets(1)

        await second.fit(to: Self.otherPane)
        await first.fit(to: Self.otherPane)
        await resizer.waitForSets(2)
        await second.fit(to: Fit.pane)
        await second.restore()

        #expect(resizer.sets == [Fit.fitted, Self.fittedToOther])
        #expect(resizer.frame == Self.fittedToOther)
        await first.restore()
    }

    @Test("the window goes back only once its last share stops, as before the first fit")
    func lastShareRestores() async {
        let resizer = FakeResizer(window: Fit.original)
        let (first, second) = Self.fitters(resizer)
        await first.fit(to: Fit.pane)
        await resizer.waitForSets(1)
        await second.fit(to: Self.otherPane)

        await first.restore()
        #expect(resizer.sets == [Fit.fitted])

        await second.restore()
        #expect(resizer.sets == [Fit.fitted, Fit.original])
        #expect(resizer.frame == Fit.original)
    }

    @Test("the first share stopping last puts the window back once, as before its fit")
    func firstStopsLast() async {
        let resizer = FakeResizer(window: Fit.original)
        let (first, second) = Self.fitters(resizer)
        await first.fit(to: Fit.pane)
        await resizer.waitForSets(1)
        await second.fit(to: Self.otherPane)

        await second.restore()
        await first.restore()
        await first.restore()

        #expect(resizer.sets == [Fit.fitted, Fit.original])
        #expect(resizer.frame == Fit.original)
    }

    // The window's last share is putting it back, and waits after a try
    // its app didn't answer, when a new share of the window starts. The
    // new share fits the window from its fitted frame but keeps the frame
    // from before the first fit, and the old share leaves the window to it.
    @Test("a share that starts while the window is put back keeps its first frame")
    func joinsDuringRestore() async {
        let resizer = FakeResizer(window: Fit.original, answers: [.acts, .unanswered])
        let windows = FittedWindows()
        let sleeper = FakePollSleeper(.stepped)
        let first = Fit.fitter(resizer, windows: windows, sleeper: sleeper)
        let second = Fit.fitter(resizer, windows: windows)
        await first.fit(to: Fit.pane)
        await resizer.waitForSets(1)
        async let restored: Void = first.restore()
        await sleeper.waitForParks(1)

        await second.fit(to: Self.otherPane)
        await resizer.waitForSets(3)
        sleeper.advance()
        await restored
        await second.restore()

        #expect(
            resizer.sets == [Fit.fitted, Fit.original, Self.fittedToOther, Fit.original])
        #expect(resizer.frame == Fit.original)
    }

    // The share that fitted the window stops while a later one still
    // shows it, as when the owner reconnects while the Mac holds a
    // dropped session. Left alone with the window, the later share fits
    // it at its next fit, and its stop puts it back once, as it first was.
    @Test("a share left alone with its window fits it at its next fit")
    func remainingShareTakesOver() async {
        let resizer = FakeResizer(window: Fit.original)
        let (first, second) = Self.fitters(resizer)
        await first.fit(to: Fit.pane)
        await resizer.waitForSets(1)
        await second.fit(to: Self.otherPane)
        await first.restore()
        #expect(resizer.sets == [Fit.fitted])

        await second.fit(to: Self.otherPane)
        await resizer.waitForSets(2)
        await second.restore()

        #expect(resizer.sets == [Fit.fitted, Self.fittedToOther, Fit.original])
        #expect(resizer.frame == Fit.original)
    }

    @Test("a share of a window put back fits it afresh")
    func laterShareFitsAgain() async {
        let resizer = FakeResizer(window: Fit.original)
        let (first, second) = Self.fitters(resizer)
        await first.fit(to: Fit.pane)
        await resizer.waitForSets(1)
        await first.restore()

        await second.fit(to: Self.otherPane)
        await resizer.waitForSets(3)
        await second.restore()

        #expect(
            resizer.sets == [Fit.fitted, Fit.original, Self.fittedToOther, Fit.original])
    }
}
