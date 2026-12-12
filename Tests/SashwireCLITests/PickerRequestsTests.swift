import SashwireCore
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

    // Sends `messages` in order, returning for each whether it goes out
    // now.
    private static func send(_ messages: [Message], _ requests: inout PickerRequests) -> [Bool] {
        messages.map { requests.send($0) }
    }

    // Takes answers until none waits, returning each answered kind.
    private static func answerAll(_ requests: inout PickerRequests) -> [Kind] {
        var kinds: [Kind] = []
        while let kind = requests.answered().kind {
            kinds.append(kind)
        }
        return kinds
    }

    @Test("answers go to the oldest request still waiting")
    func oldestFirst() {
        var requests = PickerRequests()
        #expect(requests.isEmpty)

        let sent = Self.send([.listRequest(1), .appsRequest(2)], &requests)
        #expect(sent == [true, true])
        #expect(!requests.isEmpty)

        let answered = Self.answerAll(&requests)
        #expect(answered == [.list, .apps])
        #expect(requests.isEmpty)
    }

    @Test("an answer with nothing waiting answers nothing")
    func answerWithNothingWaiting() {
        var requests = PickerRequests()

        let answer = requests.answered()

        #expect(answer.kind == nil)
        #expect(answer.release.isEmpty)
    }

    @Test("messages with no answer go out and wait for none")
    func unansweredMessages() {
        var requests = PickerRequests()

        let sent = Self.send(
            [Self.show, .clientInfo(ClientInfo(sshClient: nil)), Self.hide], &requests)

        #expect(sent == [true, true, true])
        #expect(requests.isEmpty)
    }

    @Test("held messages go out, in order, when the launch is answered")
    func heldRequests() {
        var requests = PickerRequests()

        // Nothing goes out while the launch waits, a show and a hide no
        // more than requests; a list request isn't held while one waits.
        let sent = Self.send(
            [
                .listRequest(1), .launch(2, Self.notes), .listRequest(3), Self.show,
                .appsRequest(4), Self.hide,
                .listRequest(5),
            ],
            &requests)
        let holding = requests.holds
        let list = requests.answered()
        let launch = requests.answered()

        #expect(sent == [true, true, false, false, false, false, false])
        #expect(holding)
        #expect(list.kind == .list)
        #expect(list.release.isEmpty)
        #expect(launch.kind == .launch(Self.notes))
        #expect(launch.release == [Self.show, .appsRequest(4), Self.hide])

        // The requests released now wait, and sending goes on as usual.
        #expect(!requests.holds)
        let after = Self.send([.listRequest(6)], &requests)
        let answered = Self.answerAll(&requests)
        #expect(after == [true])
        #expect(answered == [.apps, .list])
    }

    @Test("a launch held behind a launch holds what came after it")
    func launchHeldBehindLaunch() {
        var requests = PickerRequests()

        let sent = Self.send(
            [
                .launch(1, Self.notes), .appsRequest(2), .launch(3, Self.xcode), Self.show,
                .listRequest(4),
            ],
            &requests)
        let first = requests.answered()
        let appsAgain = Self.send([.appsRequest(5)], &requests)
        let apps = requests.answered()
        let second = requests.answered()
        let answered = Self.answerAll(&requests)

        #expect(sent == [true, false, false, false, false])
        #expect(first.release == [.appsRequest(2), .launch(3, Self.xcode)])
        #expect(appsAgain == [false])
        #expect(apps.kind == .apps)
        #expect(apps.release.isEmpty)
        #expect(second.kind == .launch(Self.xcode))
        #expect(second.release == [Self.show, .listRequest(4)])
        #expect(answered == [.list])
    }

    @Test("a list or apps request isn't sent or held while one of its kind waits or is held")
    func repeatsDropped() {
        var requests = PickerRequests()

        let sent = Self.send(
            [.listRequest(1), .appsRequest(2), .listRequest(3), .appsRequest(4)], &requests)
        let answered = Self.answerAll(&requests)
        let held = Self.send(
            [
                .launch(5, Self.notes), .listRequest(6), .appsRequest(7), .listRequest(8),
                .appsRequest(9),
            ],
            &requests)
        let launch = requests.answered()

        #expect(sent == [true, true, false, false])
        #expect(answered == [.list, .apps])
        #expect(held == [true, false, false, false, false])
        #expect(launch.release == [.listRequest(6), .appsRequest(7)])
        #expect(Self.answerAll(&requests) == [.list, .apps])
    }

    @Test("each request asks with its message, and is the request its message makes")
    func messages() {
        let requests: [(Kind, Message)] = [
            (.list, .listRequest(7)), (.apps, .appsRequest(7)),
            (.launch(Self.notes), .launch(7, Self.notes)),
        ]

        for (kind, message) in requests {
            #expect(kind.message(7) == message)
            #expect(Kind(message) == kind)
        }
        #expect(Kind(Self.show) == nil)
        #expect(Kind(Self.hide) == nil)
    }
}
