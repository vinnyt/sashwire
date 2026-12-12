import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

extension InputInjectorTests {
    // A raise the CLI asks for: the window is raised and confirmed
    // focused as before a press, within the same 300 ms, and nothing is
    // posted.
    @Suite("Input injector: raise", .timeLimit(.minutes(1)))
    struct Raise {
        @Test("a raise of a focused window only checks it, and posts nothing")
        func focusedOnlyChecked() async {
            let rig = InjectorRig(focus: FakeFocus(states: [.focused]))

            let result = await rig.injector.raise()

            #expect(result == nil)
            #expect(rig.focus.calls == [.state])
            #expect(rig.poster.posted.isEmpty)
        }

        @Test(
            "an unfocused window is raised, then checked every 20 ms until focused, and nothing is posted"
        )
        func raisesUntilFocused() async {
            let rig = InjectorRig(focus: FakeFocus(states: [.notFocused, .notFocused, .focused]))

            let result = await rig.injector.raise()

            #expect(result == nil)
            #expect(rig.focus.calls == [.state, .raise, .state, .state])
            #expect(rig.sleeper.recorded == [.milliseconds(20), .milliseconds(20)])
            #expect(rig.poster.posted.isEmpty)
        }

        // Each Accessibility call takes 100 ms: check, raise and check end
        // at 100, 200 and 300 ms, within the deadline; the next check ends
        // at 400 ms, past it, so the raise gives up before its ten checks.
        @Test("a raise still unconfirmed 300 ms after its first check gives up")
        func deadlineGivesUp() async {
            let clock = FakeInputClock()
            let focus = FakeFocus(
                states: [], then: .notFocused, clock: clock, callTime: .milliseconds(100))
            let rig = InjectorRig(focus: focus, clock: clock)

            let result = await rig.injector.raise()

            #expect(result == .unfocused)
            #expect(focus.calls == [.state, .raise, .state, .state])
            #expect(rig.poster.posted.isEmpty)
        }

        @Test("a raise after stop does nothing")
        func stoppedDoesNothing() async {
            let rig = InjectorRig()
            await rig.injector.stop()

            let result = await rig.injector.raise()

            #expect(result == .stopped)
            #expect(rig.focus.calls.isEmpty)
            #expect(rig.poster.posted.isEmpty)
        }

        // Posting nothing, a raise doesn't make a refusal reportable again,
        // nor use up the report a fresh injector holds.
        @Test("a raise leaves refusal reporting as it was")
        func reportStaysQuiet() async {
            let rig = InjectorRig()
            let fresh = InjectorRig()
            _ = await rig.injector.shouldReport()

            _ = await rig.injector.raise()
            _ = await fresh.injector.raise()

            #expect(await !rig.injector.shouldReport())
            #expect(await fresh.injector.shouldReport())
            #expect(rig.poster.posted.isEmpty)
            #expect(fresh.poster.posted.isEmpty)
        }
    }
}
