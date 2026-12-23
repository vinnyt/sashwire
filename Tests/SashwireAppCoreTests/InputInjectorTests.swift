import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

// Wire events injected into the shared window: the focus check before a
// press, raising and polling, the mapping following the capture, clicks
// timed on the injected clock and refusals reported once per run.
// Stopping is in InputInjectorTests+Stop.swift.
@Suite("Input injector", .timeLimit(.minutes(1)))
struct InputInjectorTests {
    typealias Fixtures = AppCoreFixtures

    @Test("a key down is posted at once when the window is focused")
    func postsWhenFocused() async {
        let rig = InjectorRig(focus: FakeFocus(states: [.focused]))

        let result = await rig.injector.inject(Fixtures.keyDown(0, "a"))

        #expect(result == .posted)
        #expect(rig.poster.posted == [Fixtures.postedKey(.down, 0, "a")])
        #expect(rig.focus.calls == [.state])
    }

    @Test("an unfocused window is raised, then checked every 20 ms until focused")
    func raisesThenPosts() async {
        let rig = InjectorRig(focus: FakeFocus(states: [.notFocused, .notFocused, .focused]))

        let result = await rig.injector.inject(Fixtures.keyDown(0, "a"))

        #expect(result == .posted)
        #expect(rig.focus.calls == [.state, .raise, .state, .state])
        #expect(rig.sleeper.recorded == [.milliseconds(20), .milliseconds(20)])
        #expect(rig.poster.posted == [Fixtures.postedKey(.down, 0, "a")])
    }

    @Test("a press is dropped when ten checks never find the window focused")
    func givesUpAfterTenChecks() async {
        let rig = InjectorRig(focus: FakeFocus(states: [], then: .notFocused))

        let result = await rig.injector.inject(Fixtures.keyDown(0, "a"))

        #expect(result == .dropped(.unfocused))
        #expect(rig.poster.posted.isEmpty)
        #expect(rig.sleeper.recorded == Array(repeating: .milliseconds(20), count: 10))
        #expect(rig.focus.calls == [.state, .raise] + Array(repeating: .state, count: 10))
    }

    // Each Accessibility call takes 100 ms: check, raise and check end at
    // 100, 200 and 300 ms, within the deadline; the next check ends at
    // 400 ms, past it.
    @Test("a press still unconfirmed 300 ms after its first check is dropped")
    func focusDeadlineDrops() async {
        let clock = FakeInputClock()
        let focus = FakeFocus(
            states: [], then: .notFocused, clock: clock, callTime: .milliseconds(100))
        let rig = InjectorRig(focus: focus, clock: clock)

        let result = await rig.injector.inject(Fixtures.keyDown(0, "a"))

        #expect(result == .dropped(.unfocused))
        #expect(rig.poster.posted.isEmpty)
        #expect(focus.calls == [.state, .raise, .state, .state])
    }

    @Test("a press confirmed focused at the deadline is posted")
    func focusAtDeadlinePosts() async {
        let clock = FakeInputClock()
        let focus = FakeFocus(
            states: [.notFocused, .focused], clock: clock, callTime: .milliseconds(100))
        let rig = InjectorRig(focus: focus, clock: clock)

        let result = await rig.injector.inject(Fixtures.keyDown(0, "a"))

        #expect(result == .posted)
        #expect(rig.poster.posted == [Fixtures.postedKey(.down, 0, "a")])
        #expect(focus.calls == [.state, .raise, .state])
    }

    @Test("a window found focused only after the deadline gets no press")
    func lateFocusDropped() async {
        let clock = FakeInputClock()
        let focus = FakeFocus(states: [.focused], clock: clock, callTime: .milliseconds(301))
        let rig = InjectorRig(focus: focus, clock: clock)

        let result = await rig.injector.inject(Fixtures.keyDown(0, "a"))

        #expect(result == .dropped(.unfocused))
        #expect(rig.poster.posted.isEmpty)
        #expect(focus.calls == [.state])
    }

    @Test(
        "a press is dropped without waiting when the window can't be raised",
        arguments: [RaiseResult.notFound, .failed])
    func raiseFailureDrops(raise: RaiseResult) async {
        let rig = InjectorRig(focus: FakeFocus(states: [.notFocused], raise: raise))

        let result = await rig.injector.inject(Fixtures.keyDown(0, "a"))

        #expect(result == .dropped(.unfocused))
        #expect(rig.poster.posted.isEmpty)
        #expect(rig.sleeper.recorded.isEmpty)
        #expect(rig.focus.calls == [.state, .raise])
    }

    @Test("a press is dropped when a wait between checks fails")
    func pauseFailureDrops() async {
        let rig = InjectorRig(
            focus: FakeFocus(states: [.notFocused]), sleeper: FakePollSleeper(.failing))

        let result = await rig.injector.inject(Fixtures.keyDown(0, "a"))

        #expect(result == .dropped(.unfocused))
        #expect(rig.poster.posted.isEmpty)
        #expect(rig.focus.calls == [.state, .raise])
    }

    @Test("a release follows its press without a focus check")
    func upsSkipFocus() async {
        let rig = InjectorRig(focus: FakeFocus(states: [.focused]))
        _ = await rig.injector.inject(Fixtures.keyDown(0, "a"))

        let result = await rig.injector.inject(Fixtures.keyUp(0))

        #expect(result == .posted)
        #expect(
            rig.poster.posted == [Fixtures.postedKey(.down, 0, "a"), Fixtures.postedKey(.up, 0)])
        #expect(rig.focus.calls == [.state])
    }

    // A repeat goes only to the window that is still focused, but never
    // raises it: it is dropped rather than wait, and its key stays held.
    @Test("a repeat is posted after one focus check")
    func repeatChecksOnce() async {
        let rig = InjectorRig(focus: FakeFocus(states: [.focused, .focused]))
        _ = await rig.injector.inject(Fixtures.keyDown(0, "a"))

        let result = await rig.injector.inject(Fixtures.keyDown(0, "a"))

        #expect(result == .posted)
        #expect(rig.poster.posted.last == Fixtures.postedKey(.autorepeat, 0, "a"))
        #expect(rig.focus.calls == [.state, .state])
    }

    @Test("a repeat while the window isn't focused is dropped, and the key's up still posts")
    func unfocusedRepeatDropped() async {
        let rig = InjectorRig(focus: FakeFocus(states: [.focused], then: .notFocused))
        _ = await rig.injector.inject(Fixtures.keyDown(0, "a"))

        let repeated = await rig.injector.inject(Fixtures.keyDown(0, "a"))
        let released = await rig.injector.inject(Fixtures.keyUp(0))

        #expect(repeated == .dropped(.unfocused))
        #expect(released == .posted)
        #expect(
            rig.poster.posted == [Fixtures.postedKey(.down, 0, "a"), Fixtures.postedKey(.up, 0)])
        #expect(rig.focus.calls == [.state, .state])
        #expect(rig.sleeper.recorded.isEmpty)
    }

    @Test("an event that plans nothing is dropped")
    func emptyPlanDropped() async {
        let rig = InjectorRig()

        let result = await rig.injector.inject(Fixtures.keyUp(0))

        #expect(result == .dropped(.nothingToPost))
        #expect(rig.poster.posted.isEmpty)
    }

    @Test("a picture of a new capture configuration moves the mapping")
    func reconfigureMovesMapping() async {
        let rig = InjectorRig()
        await rig.injector.noteFrame(
            width: 1600, height: 800,
            config: CaptureConfig(
                displayID: 2, sourceRect: Fixtures.rect(0, 0, 800, 400),
                outputSize: PixelSize(width: 1600, height: 800)))

        _ = await rig.injector.inject(Fixtures.mouse(.down, .left))

        let point = Point(x: -1720, y: -80)
        #expect(
            rig.poster.posted.last == Fixtures.postedMouse(.down, .left, at: point, clickCount: 1))
    }

    @Test("the size of the last frame sent rescales the mapping")
    func noteFrameRescales() async {
        let rig = InjectorRig()
        await rig.injector.noteFrame(width: 16, height: 8)

        _ = await rig.injector.inject(Fixtures.mouse(.down, .left, at: Point(x: 8, y: 4)))

        let point = Point(x: -1420, y: 120)
        #expect(
            rig.poster.posted.last == Fixtures.postedMouse(.down, .left, at: point, clickCount: 1))
    }

    @Test("clicks are counted on the injected clock")
    func clockCountsClicks() async {
        let rig = InjectorRig()
        let injector = rig.injector
        _ = await injector.inject(Fixtures.mouse(.down, .left))
        _ = await injector.inject(Fixtures.mouse(.up, .left))
        rig.clock.advance(by: .milliseconds(100))

        _ = await injector.inject(Fixtures.mouse(.down, .left))
        let second = rig.poster.posted.last
        _ = await injector.inject(Fixtures.mouse(.up, .left))
        rig.clock.advance(by: .milliseconds(600))
        _ = await injector.inject(Fixtures.mouse(.down, .left))
        let third = rig.poster.posted.last

        #expect(second == Fixtures.postedMouse(.down, .left, clickCount: 2))
        #expect(third == Fixtures.postedMouse(.down, .left, clickCount: 1))
    }

    @Test("a refusal is reported once, and again after input is posted")
    func reportsOncePerRun() async {
        let rig = InjectorRig()

        let first = await rig.injector.shouldReport()
        let second = await rig.injector.shouldReport()
        _ = await rig.injector.inject(Fixtures.keyDown(0, "a"))
        let afterPost = await rig.injector.shouldReport()

        #expect(first)
        #expect(!second)
        #expect(afterPost)
    }

    @Test("a dropped event doesn't make a refusal reportable again")
    func dropKeepsReportQuiet() async {
        let rig = InjectorRig()
        _ = await rig.injector.shouldReport()

        _ = await rig.injector.inject(Fixtures.keyUp(0))

        #expect(await !rig.injector.shouldReport())
    }
}

// An injector for window 42 of app 100, mapped by `geometry`
// (`inputGeometry` unless given), with a fake at every seam. The window is
// always focused unless `focus` says.
struct InjectorRig {
    let poster = FakePoster()
    let focus: FakeFocus
    let sleeper: FakePollSleeper
    let clock: FakeInputClock
    let permissions = FakePermissions()
    let injector: InputInjector

    init(
        focus: FakeFocus = FakeFocus(states: []),
        sleeper: FakePollSleeper = FakePollSleeper(.immediate),
        clock: FakeInputClock = FakeInputClock(),
        geometry: ShareGeometry = AppCoreFixtures.inputGeometry
    ) {
        self.focus = focus
        self.sleeper = sleeper
        self.clock = clock
        let dependencies = InputDependencies(
            poster: poster, focus: focus, sleeper: sleeper, clock: clock)
        injector = InputInjector(
            target: FocusTarget(pid: 100, windowID: 42), geometry: geometry,
            dependencies: dependencies, permissions: permissions)
    }
}
