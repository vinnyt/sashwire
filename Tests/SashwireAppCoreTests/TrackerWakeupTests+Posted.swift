import SashwireCore
import Testing

@testable import SashwireAppCore

extension TrackerWakeupTests {
    typealias Fixtures = AppCoreFixtures

    // A menu opens on a button's press, a panel or sheet opens or closes
    // on its release, a few milliseconds after the event is posted: the
    // tracker reads shortly after (`CaptureTracker.followUps`). A key
    // (⌘O, Esc, Return) acts on its down, so by its up the change is made:
    // the tracker reads at once.
    @Test(
        "a posted button press or release asks for reads shortly after",
        arguments: [
            Fixtures.mouse(.down, .left), Fixtures.mouse(.up, .left),
            Fixtures.mouse(.down, .right), Fixtures.mouse(.up, .middle),
        ])
    func buttonAsksFollowUps(event: InputEvent) async {
        let wakeup = TrackerWakeup()

        wakeup.posted(event)

        await wakeup.wait()
        #expect(wakeup.takePress())
    }

    @Test("a posted key up asks for a read at once")
    func keyUpAsksRead() async {
        let wakeup = TrackerWakeup()

        wakeup.posted(Fixtures.keyUp(0))

        await wakeup.wait()
        #expect(!wakeup.takePress())
    }

    @Test(
        "a posted key down, move, drag or scroll asks for no read",
        arguments: [
            Fixtures.keyDown(0, "a"), Fixtures.mouse(.move, .noButton),
            Fixtures.mouse(.drag, .left), Fixtures.mouse(.scroll, .noButton, scrollY: 3),
        ])
    func otherAsksNone(event: InputEvent) async {
        let wakeup = TrackerWakeup()

        wakeup.posted(event)
        wakeup.posted(Fixtures.keyUp(0))

        // Only the key up's signal is pending.
        await wakeup.wait()
        #expect(!wakeup.takePress())
    }
}
