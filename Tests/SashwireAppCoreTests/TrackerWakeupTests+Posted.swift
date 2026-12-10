import SashwireCore
import Testing

@testable import SashwireAppCore

extension TrackerWakeupTests {
    typealias Fixtures = AppCoreFixtures

    // A menu opens on a button's press, a panel or sheet opens or closes
    // on its release, a few milliseconds after the event is posted: the
    // tracker reads shortly after (`CaptureTracker.followUps`). A key
    // (⌘O, Esc, Return) acts on its down, so by its up the change is made:
    // the tracker reads at once, and once more for what comes late. A key
    // with no key code is typed down and up at once, and the CLI sends no
    // up for it (CAS-110 review 2): its down counts as its up.
    @Test(
        "a posted event asks for the reads its kind brings",
        arguments: [
            (Fixtures.mouse(.down, .left), ReadRequest.press),
            (Fixtures.mouse(.down, .right), .press),
            (Fixtures.mouse(.up, .left), .release),
            (Fixtures.mouse(.up, .middle), .release),
            (Fixtures.keyUp(0), .keyUp),
            (Fixtures.keyDown(nil, "\u{E9}"), .keyUp),
        ] as [(InputEvent, ReadRequest)])
    func requestOfEvent(event: InputEvent, request: ReadRequest) {
        #expect(ReadRequest(posted: event) == request)
    }

    @Test(
        "a posted key down with a key code, move, drag or scroll asks for no read",
        arguments: [
            Fixtures.keyDown(0, "a"), Fixtures.mouse(.move, .noButton),
            Fixtures.mouse(.drag, .left), Fixtures.mouse(.scroll, .noButton, scrollY: 3),
        ])
    func otherAsksNone(event: InputEvent) {
        #expect(ReadRequest(posted: event) == nil)
    }

    @Test("a posted event's request wakes the tracker, which then takes it once")
    func postedWakes() async {
        let wakeup = TrackerWakeup()

        wakeup.posted(Fixtures.mouse(.down, .left))

        await wakeup.wait()
        #expect(wakeup.takeRequest() == .press)
        #expect(wakeup.takeRequest() == nil)
    }

    // The tracker takes a request when it wakes; two before it does
    // leave the later.
    @Test("a request replaces one not taken yet")
    func laterReplaces() {
        let wakeup = TrackerWakeup()

        wakeup.ask(.press)
        wakeup.ask(.release)

        #expect(wakeup.takeRequest() == .release)
    }

    @Test("a plain signal asks for no request")
    func plainSignal() async {
        let wakeup = TrackerWakeup()

        wakeup.signal()

        await wakeup.wait()
        #expect(wakeup.takeRequest() == nil)
    }
}
