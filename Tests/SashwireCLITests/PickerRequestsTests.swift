import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

@Suite("Picker requests")
struct PickerRequestsTests {
    typealias Kind = PickerRequests.Kind

    // Notes and Xcode, as launches name them.
    private static let notes = LaunchTarget(
        bundleID: "com.apple.Notes", folder: .system, fileName: "Notes.app")
    private static let xcode = LaunchTarget(
        bundleID: "com.apple.dt.Xcode", folder: .applications, fileName: "Xcode.app")

    // A window's show and hide: messages with no answer to wait for.
    private static let show = Message.show(
        PaneSize(windowID: 42, pixelWidth: 800, pixelHeight: 460))
    private static let hide = Message.hide(windowID: 42)

    // Answers the requests `ids` name, in turn, returning the kind each
    // answered: nil where none waited.
    private static func answer(_ ids: [RequestID], _ requests: inout PickerRequests) -> [Kind?] {
        ids.map { requests.answered($0) }
    }

    @Test("answers go to the request their id names, in any order")
    func byID() {
        var requests = PickerRequests()
        #expect(requests.isEmpty)

        requests.sent(1, as: .list)
        requests.sent(2, as: .apps)
        #expect(!requests.isEmpty)

        #expect(requests.answered(2) == .apps)
        #expect(requests.answered(1) == .list)
        #expect(requests.isEmpty)
    }

    @Test("an answer with nothing waiting answers nothing")
    func answerWithNothingWaiting() {
        var requests = PickerRequests()

        let answer = requests.answered(9)

        #expect(answer == nil)
    }

    @Test("an answer naming no request waiting answers nothing; the one waiting still waits")
    func unknownID() {
        var requests = PickerRequests()
        requests.sent(1, as: .list)

        let stray = requests.answered(9)
        let list = requests.answered(1)
        let again = requests.answered(1)

        #expect(stray == nil)
        #expect(list == .list)
        #expect(again == nil)
        #expect(requests.isEmpty)
    }

    @Test("a request sent waits until its answer")
    func waitsForSent() {
        var requests = PickerRequests()
        requests.sent(1, as: .list)
        requests.sent(2, as: .launch(Self.notes))
        requests.sent(3, as: .apps)
        let waiting = [Kind.list, .launch(Self.notes), .apps].map(requests.waits)

        _ = requests.answered(1)

        #expect(waiting == [true, true, true])
        #expect(!requests.waits(.list))
        #expect(requests.waits(.apps))
    }

    @Test("messages with no answer go out and wait for none")
    func unansweredMessages() async {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = start
        let messages = [Self.show, .clientInfo(ClientInfo(sshClient: "10.0.0.12")), Self.hide]

        for message in messages {
            await flow.send(message, &state)
        }

        #expect(await LaunchListFlowTests.sent(fake, state) == messages)
        #expect(state.requests.isEmpty)
    }

    @Test("nothing is held while a launch waits")
    func nothingHeld() {
        var requests = PickerRequests()

        requests.sent(3, as: .launch(Self.notes))

        #expect(requests.admits(.list))
        #expect(requests.admits(.apps))
    }

    @Test("a list or apps request isn't admitted while one of its kind waits; a launch always is")
    func repeatsRefused() {
        var requests = PickerRequests()
        requests.sent(1, as: .list)
        requests.sent(2, as: .apps)
        requests.sent(3, as: .launch(Self.notes))
        let kinds = [Kind.list, .apps, .launch(Self.notes), .launch(Self.xcode)]
        let admitted = kinds.map(requests.admits)

        let answered = Self.answer([1, 2], &requests)

        #expect(admitted == [false, false, true, true])
        #expect(answered == [.list, .apps])
        #expect(requests.admits(.list))
        #expect(requests.admits(.apps))
    }

    @Test("each request asks with its message")
    func messages() {
        let requests: [(Kind, Message)] = [
            (.list, .listRequest(7)), (.apps, .appsRequest(7)),
            (.launch(Self.notes), .launch(7, Self.notes)),
        ]

        for (kind, message) in requests {
            #expect(kind.message(7) == message)
        }
    }
}
