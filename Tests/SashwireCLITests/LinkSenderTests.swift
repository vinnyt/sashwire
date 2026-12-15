import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

// Sending a show's messages without making the show wait for the app.
@Suite("Link sender", .timeLimit(.minutes(1)))
struct LinkSenderTests {
    // Message `number`, told apart from the others by its window id: a
    // key typed as text, which a full queue drops.
    static func message(_ number: Int) -> Message {
        .input(
            .key(
                KeyEvent(
                    windowID: UInt32(number), keyCode: nil, text: "a", modifiers: [],
                    phase: .down)))
    }

    // Key `keyCode` of window 42 going `phase`.
    static func key(_ keyCode: UInt16, _ phase: KeyPhase) -> Message {
        .input(
            .key(KeyEvent(windowID: 42, keyCode: keyCode, text: "", modifiers: [], phase: phase)))
    }

    // `button` of window 42 going `action`.
    static func button(_ button: MouseButton, _ action: MouseAction) -> Message {
        .input(
            .mouse(
                MouseEvent(
                    windowID: 42, x: 1, y: 1, button: button, action: action, scrollX: 0,
                    scrollY: 0, modifiers: [])))
    }

    // The pane of window `window`, `width` pixels wide.
    static func resize(_ width: UInt32, window: UInt32 = 42) -> Message {
        .resize(PaneSize(windowID: window, pixelWidth: width, pixelHeight: 460))
    }

    // A sender over an app that stays connected and whose sends do as
    // `sending` says, and that app.
    static func sender(_ sending: FakeLink.Sending = .succeeds) -> (LinkSender, FakeLink) {
        let fake = FakeLink([], then: .staysOpen, sending: sending)
        return (LinkSender(AppLink(fake)), fake)
    }

    // Fills `sender`'s queue: message 0 is sent and held there, as `fake`
    // holds every send, and `pendingLimit` more wait behind it.
    static func fill(_ sender: LinkSender, _ fake: FakeLink) async {
        await sender.queue(message(0))
        await fake.waitForAttempted { $0.count == 1 }
        for number in 1...LinkSender.pendingLimit {
            await sender.queue(message(number))
        }
    }

    @Test("messages go out in the order they were queued")
    func sendsInOrder() async {
        let (sender, fake) = Self.sender()

        for number in 1...3 {
            await sender.queue(Self.message(number))
        }

        await fake.waitForSent { $0.count == 3 }
        #expect(fake.sent == (1...3).map(Self.message))
    }

    @Test("queueing returns while the app isn't reading; the messages go once it reads")
    func queueingNeverWaits() async {
        let (sender, fake) = Self.sender(.heldAfter(0))

        for number in 1...3 {
            await sender.queue(Self.message(number))
        }
        await fake.waitForAttempted { $0.count == 1 }

        #expect(fake.sent.isEmpty)
        #expect(await sender.waitingCount == 2)
        fake.releaseSends()
        await fake.waitForSent { $0.count == 3 }
        #expect(fake.sent == (1...3).map(Self.message))
    }

    @Test("past the cap of waiting messages, new ones are dropped")
    func waitingCapped() async {
        let (sender, fake) = Self.sender(.heldAfter(0))
        await sender.queue(Self.message(0))
        await fake.waitForAttempted { $0.count == 1 }

        for number in 1...(LinkSender.pendingLimit + 2) {
            await sender.queue(Self.message(number))
        }
        #expect(await sender.waitingCount == LinkSender.pendingLimit)
        fake.releaseSends()
        await fake.waitForSent { $0.count == LinkSender.pendingLimit + 1 }

        // Queued once the rest went: had any dropped one waited, it would
        // go out before this.
        let last = Self.message(LinkSender.pendingLimit + 3)
        await sender.queue(last)
        await fake.waitForSent { $0.contains(last) }
        #expect(fake.sent == (0...LinkSender.pendingLimit).map(Self.message) + [last])
    }

    @Test("stopping drops what waits, takes nothing more, and tells a send is under way")
    func stopDropsWaiting() async {
        let (sender, fake) = Self.sender(.heldAfter(0))
        await sender.queue(Self.message(1))
        await sender.queue(Self.message(2))
        await fake.waitForAttempted { $0.count == 1 }

        let sending = await sender.stop()
        await sender.queue(Self.message(3))

        #expect(sending)
        #expect(await sender.waitingCount == 0)
        #expect(fake.attempted == [Self.message(1)])
        fake.releaseSends()
        await fake.waitForSent { $0.count == 1 }
    }

    // One message is in flight while the rest fill the queue; the next
    // down takes its last place.
    @Test("past the cap the up of a down that went in still goes; a dropped down's up doesn't")
    func admittedUpsKept() async {
        let (sender, fake) = Self.sender(.heldAfter(0))
        await sender.queue(Self.message(0))
        await fake.waitForAttempted { $0.count == 1 }
        for number in 1...(LinkSender.pendingLimit - 2) {
            await sender.queue(Self.message(number))
        }

        let admitted = [Self.key(0x00, .down), Self.button(.left, .down)]
        for message in admitted {
            await sender.queue(message)
        }
        let pastCap = [
            Self.key(0x0B, .down), Self.key(0x00, .down), Self.key(0x00, .up),
            Self.button(.right, .down), Self.button(.left, .up), Self.key(0x0B, .up),
            Self.button(.right, .up),
        ]
        for message in pastCap {
            await sender.queue(message)
        }

        #expect(await sender.waitingCount == LinkSender.pendingLimit + 2)
        fake.releaseSends()
        await fake.waitForSent { $0.count == LinkSender.pendingLimit + 3 }
        // Queued once the rest went: anything wrongly kept would go first.
        let last = Self.message(LinkSender.pendingLimit)
        await sender.queue(last)
        await fake.waitForSent { $0.contains(last) }
        #expect(
            Array(fake.sent.suffix(5))
                == admitted + [Self.key(0x00, .up), Self.button(.left, .up), last])
    }

    @Test("past the cap a key typed as text and an up never sent down are dropped")
    func unpairedPastCapDropped() async {
        let (sender, fake) = Self.sender(.heldAfter(0))
        await sender.queue(Self.message(0))
        await fake.waitForAttempted { $0.count == 1 }
        for number in 1...LinkSender.pendingLimit {
            await sender.queue(Self.message(number))
        }

        let text = KeyEvent(windowID: 42, keyCode: nil, text: "é", modifiers: [], phase: .down)
        await sender.queue(.input(.key(text)))
        await sender.queue(Self.key(0x0B, .up))

        #expect(await sender.waitingCount == LinkSender.pendingLimit)
        fake.releaseSends()
        await fake.waitForSent { $0.count == LinkSender.pendingLimit + 1 }
    }

    @Test("a resize replaces one still waiting, and joins even a full queue")
    func latestResizeKept() async {
        let (sender, fake) = Self.sender(.heldAfter(0))
        await sender.queue(Self.message(0))
        await fake.waitForAttempted { $0.count == 1 }
        for number in 1...LinkSender.pendingLimit {
            await sender.queue(Self.message(number))
        }

        await sender.queue(Self.resize(100))
        await sender.queue(Self.resize(200))

        #expect(await sender.waitingCount == LinkSender.pendingLimit + 1)
        fake.releaseSends()
        await fake.waitForSent { $0.count == LinkSender.pendingLimit + 2 }
        #expect(fake.sent.last == Self.resize(200))
        #expect(!fake.sent.contains(Self.resize(100)))
    }

    @Test("a resize waiting among other messages is replaced where it waits")
    func waitingResizeReplaced() async {
        let (sender, fake) = Self.sender(.heldAfter(0))
        await sender.queue(Self.message(0))
        await fake.waitForAttempted { $0.count == 1 }

        for message in [Self.resize(100), Self.message(1), Self.resize(200)] {
            await sender.queue(message)
        }
        fake.releaseSends()
        await fake.waitForSent { $0.count == 3 }

        #expect(fake.sent == [Self.message(0), Self.resize(200), Self.message(1)])
    }

    @Test("past the cap requests, and a window's show and hide, still go")
    func requestsPastCap() async {
        let (sender, fake) = Self.sender(.heldAfter(0))
        await Self.fill(sender, fake)
        let always: [Message] = [
            .listRequest(1), .appsRequest(2), LaunchListFlowTests.launchNotes(3),
            .show(ShowRig.pane), .hide(windowID: 42),
        ]

        for message in always {
            await sender.queue(message)
        }
        fake.releaseSends()
        await fake.waitForSent { $0.count == LinkSender.pendingLimit + 1 }

        // Queued once the rest went: it goes right after what was kept.
        let last = Self.message(LinkSender.pendingLimit + 1)
        await sender.queue(last)
        await fake.waitForSent { $0.contains(last) }
        #expect(Array(fake.sent.dropFirst(LinkSender.pendingLimit + 1)) == always + [last])
    }

    @Test("stopping a sender with nothing to send tells no send is under way")
    func stopWhenIdle() async {
        let (sender, _) = Self.sender()

        #expect(await sender.stop() == false)
    }

    @Test("as many messages wait as two whole pastes make, a down and an up a character, and 1,024")
    func pendingLimit() {
        #expect(LinkSender.pendingLimit == 2 * InputForwarder.maxPasteCharacters + 1024)
    }
}
