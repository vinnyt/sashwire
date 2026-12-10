import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

extension InputInjectorTests {
    // Stopping: what is held is released once, later input is refused, and
    // a press still waiting for focus is dropped when the wait ends.
    @Suite("Input injector: stopping", .timeLimit(.minutes(1)))
    struct Stop {
        @Test("stopping releases the held button, then the held key")
        func stopReleasesHeld() async {
            let rig = InjectorRig()
            #expect(await rig.injector.inject(Fixtures.keyDown(0, "a")) == .posted)
            #expect(await rig.injector.inject(Fixtures.mouse(.down, .left)) == .posted)

            await rig.injector.stop()

            #expect(
                Array(rig.poster.posted.suffix(2)) == [
                    Fixtures.postedMouse(.up, .left, clickCount: 1), Fixtures.postedKey(.up, 0),
                ])
        }

        // A refused event can't release what it would have: the session
        // releases everything held instead, and input goes on.
        @Test("releasing what is held keeps the injector running and refusals quiet")
        func releaseHeldKeepsRunning() async {
            let rig = InjectorRig()
            #expect(await rig.injector.inject(Fixtures.keyDown(0, "a")) == .posted)
            #expect(await rig.injector.shouldReport())

            await rig.injector.releaseHeld()
            await rig.injector.releaseHeld()

            #expect(
                rig.poster.posted == [
                    Fixtures.postedKey(.down, 0, "a"), Fixtures.postedKey(.up, 0),
                ])
            #expect(await !rig.injector.shouldReport())
            #expect(await rig.injector.inject(Fixtures.keyDown(0, "a")) == .posted)
            #expect(rig.poster.posted.last == Fixtures.postedKey(.down, 0, "a"))
            #expect(rig.focus.calls == [.state, .state])
        }

        @Test("input after stopping is refused")
        func stoppedRefusesInput() async {
            let rig = InjectorRig()
            await rig.injector.stop()

            let result = await rig.injector.inject(Fixtures.keyDown(0, "a"))

            #expect(result == .dropped(.stopped))
            #expect(rig.poster.posted.isEmpty)
            #expect(rig.focus.calls.isEmpty)
        }

        @Test("stopping twice releases once")
        func stopTwiceReleasesOnce() async {
            let rig = InjectorRig()
            _ = await rig.injector.inject(Fixtures.keyDown(0, "a"))
            await rig.injector.stop()
            let released = rig.poster.posted
            #expect(released.last == Fixtures.postedKey(.up, 0))

            await rig.injector.stop()

            #expect(rig.poster.posted == released)
        }

        @Test("stopping while a press waits for the raise drops the press")
        func stopDuringFocusWait() async {
            let focus = FakeFocus(states: [.notFocused], raises: .held)
            let rig = InjectorRig(focus: focus)
            let injector = rig.injector
            let pressing = Task { await injector.inject(Fixtures.keyDown(0, "a")) }
            await focus.raiseGate.waitForArrivals(1)

            await injector.stop()
            focus.raiseGate.release()

            #expect(await pressing.value == .dropped(.stopped))
            #expect(rig.poster.posted.isEmpty)
            #expect(focus.calls == [.state, .raise])
        }

        // Review Focus 1: the share ends while A is held and B's press
        // waits for the raise. A comes up once; B is never posted.
        @Test("stopping while a press waits releases the held key once and drops the press")
        func stopMidPressReleasesHeld() async {
            let focus = FakeFocus(states: [.focused, .notFocused], raises: .held)
            let rig = InjectorRig(focus: focus)
            let injector = rig.injector
            #expect(await injector.inject(Fixtures.keyDown(0, "a")) == .posted)
            let pressing = Task { await injector.inject(Fixtures.keyDown(11, "b")) }
            await focus.raiseGate.waitForArrivals(1)

            await injector.stop()
            focus.raiseGate.release()

            #expect(await pressing.value == .dropped(.stopped))
            #expect(
                rig.poster.posted == [
                    Fixtures.postedKey(.down, 0, "a"), Fixtures.postedKey(.up, 0),
                ])
            #expect(focus.calls == [.state, .state, .raise])
        }

        @Test("stopping while a press waits between checks drops the press")
        func stopDuringPause() async {
            let pause = Gate(.held)
            let rig = InjectorRig(
                focus: FakeFocus(states: [.notFocused]), sleeper: FakePollSleeper(.held(pause)))
            let injector = rig.injector
            let pressing = Task { await injector.inject(Fixtures.keyDown(0, "a")) }
            await pause.waitForArrivals(1)

            await injector.stop()
            pause.release()

            #expect(await pressing.value == .dropped(.stopped))
            #expect(rig.poster.posted.isEmpty)
            #expect(rig.focus.calls == [.state, .raise])
        }
    }
}
