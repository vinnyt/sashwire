import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias Follow = WindowFollowTests
private typealias Help = HelpTests
private typealias Launch = LaunchListFlowTests
private typealias LoopErrors = ShowFlowLoopTests.Errors

// The app's replies and errors in the session, all through
// `ShowFlow.handleServerMessage(_:_:)`: a reply answers the request whose
// id it carries, and an error the request or window its key names.
// Driven a step at a time in a Kitty terminal.
@Suite("Server messages: by id and key", .timeLimit(.minutes(1)))
struct ServerRoutingTests {
    // What the pane shows when the message comes.
    enum PaneState: CaseIterable, Sendable {
        // The window list, its list request waiting.
        case picker

        // Window 42, after its first frame.
        case shown
    }

    // Where the pane went after it left window 42.
    enum MovedOn: CaseIterable, Sendable {
        // The window list, which prefix w opened.
        case picker

        // Window 50, shown from that list, after its first frame.
        case otherWindow
    }

    // Window 50 of Safari, one it opened during the show.
    static let other: ResolvedWindow = {
        let safari = WindowHintTests.safari(more: 1)
        return ResolvedWindow(app: safari, window: safari.windows[1])
    }()

    @Test("replies that come out of order each answer their own request")
    func outOfOrder() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = Launch.steps(over: FakeLink([], then: .staysOpen), in: terminal)
        var state = start
        try await flow.enterWindowList(&state)
        // Enter on Launch…, the only row while the window list reads.
        try await flow.read(Data(Launch.enter.utf8), &state)

        try await flow.handleServerMessage(.appsReply(2, Launch.installed), &state)
        try await flow.handleServerMessage(.listReply(1, PickerFlowTests.apps), &state)
        let launchList = terminal.written.last
        let answered = state.requests.isEmpty
        try await flow.read(Data(Launch.escape.utf8), &state)

        #expect(launchList == Data(Launch.screen(Launch.listed).utf8))
        #expect(answered)
        let windowList = PickerRig.screen(PickerRig.listing(PickerFlowTests.apps))
        #expect(terminal.written.last == Data(windowList.utf8))
        flow.stopTicker(&state)
    }

    // Review Focus 2.
    @Test("a reply or error naming no waiting request changes nothing")
    func strayAnswers() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = Launch.steps(over: FakeLink([], then: .staysOpen), in: terminal)
        var state = start
        try await flow.enterWindowList(&state)
        try await flow.handleServerMessage(.listReply(1, PickerFlowTests.apps), &state)
        let drawn = terminal.written.count

        let strays: [Message] = [
            .listReply(9, []), .appsReply(9, []), .launchReply(9, Launch.started),
            .error(PickerFlowTests.refusal.keyed(.request(9))),
        ]
        for stray in strays {
            try await flow.handleServerMessage(stray, &state)
        }

        #expect(terminal.written.count == drawn)
        #expect(state.shown == nil)
        flow.stopTicker(&state)
    }

    // Review Focus 2.
    @Test("an error for a window no longer shown changes nothing", arguments: MovedOn.allCases)
    func lateWindowError(movedOn: MovedOn) async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = await Help.showing(start, modes: ShowRig.kitty)
        try await flow.pickAnother(&state)
        if movedOn == .otherWindow {
            try await flow.showWindow(Self.other, origin: .picker, &state)
            state.shown?.lastFrame = ShowFlowLoopTests.frame(1, windowID: 50)
        }
        let written = terminal.written.count

        let closed = LoopErrors.windowClosed.keyed(.window(42))
        try await flow.handleServerMessage(.error(closed), &state)

        #expect(state.shown?.window == (movedOn == .picker ? nil : Self.other))
        #expect(terminal.written.count == written)
        flow.stopTicker(&state)
    }

    // Review Focus 3.
    @Test("an error with neither id ends the run with its message", arguments: PaneState.allCases)
    func unkeyedEnds(pane: PaneState) async throws {
        let (flow, start) = PickerRig.steps()
        var state = start
        switch pane {
        case .picker:
            try await flow.enterWindowList(&state)
        case .shown:
            state = await Help.showing(start)
        }

        var end: ShowEnd?
        do throws(ShowEnd) {
            try await flow.handleServerMessage(.error(PickerFlowTests.refusal), &state)
        } catch {
            end = error
        }

        #expect(end == .failed(.server(PickerFlowTests.refusal)))
        flow.stopTicker(&state)
    }

    @Test("a list refusal of another code after the first frame opens the picker; Esc goes back")
    func otherListRefusal() async throws {
        let (flow, start) = PickerRig.steps()
        var state = await Help.showing(start, modes: ShowRig.kitty)
        // The hint's list, the run's first request.
        await flow.handleTick(state.tickToken, &state)

        let refusal = ErrorReply(code: .notAllowed, message: "No.", key: .request(1))
        try await flow.handleServerMessage(.error(refusal), &state)
        let left = state.shown == nil
        let notice = state.picker.notice
        let returnWindow = state.picker.returnWindow
        try await flow.read(Data(PickerSwitchTests.kittyEscape.utf8), &state)

        #expect(left)
        #expect(notice == PickerNotice(text: "No."))
        #expect(returnWindow == ShowRig.window)
        #expect(state.shown?.window == ShowRig.window)
        flow.stopTicker(&state)
    }

    // 1.1 ended the run here: its errors had no key, so one of another
    // code was taken as the closed window's. Keyed to the wait's list
    // request, it ends the wait as a failure does.
    @Test(
        "a list refusal of another code during the follow opens the picker with the closed notice")
    func otherListRefusalInFollow() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = await Help.showing(start)
        // The window closes; the wait's list is the run's first request.
        try await Follow.close(flow, &state)

        let refusal = ErrorReply(code: .notAllowed, message: "No.", key: .request(1))
        try await flow.handleServerMessage(.error(refusal), &state)

        #expect(state.shown == nil)
        #expect(state.picker.notice == WindowPicker.closedNotice(ShowRig.title))
        #expect(state.picker.returnWindow == nil)
        #expect(
            await Launch.sent(fake, state) == [
                .listRequest(1), .hide(windowID: 42), .listRequest(2),
            ])
        flow.stopTicker(&state)
    }

    @Test("a reply whose type doesn't match its request answers it and is dropped")
    func mismatchedReply() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = start
        try await flow.enterWindowList(&state)
        let drawn = terminal.written.count

        try await flow.handleServerMessage(.appsReply(1, Launch.installed), &state)

        #expect(state.requests.isEmpty)
        #expect(terminal.written.count == drawn)
        flow.stopTicker(&state)
    }
}
