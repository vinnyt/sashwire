import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias Help = HelpTests
private typealias Launch = LaunchListFlowTests

// Setup at the Mac unfinished while a window is shown: the app refuses
// with `.permissionMissing` (`ShowRig.refusal`), and the window gives way
// to the picker with the app's message in its header. No window is there
// to go back to, so Esc quits.
@Suite("Show flow: setup unfinished", .timeLimit(.minutes(1)))
struct ShowFlowSetupTests {
    // Every way out of the picker a setup refusal opened, in a legacy
    // terminal: a closed window has no window to close there.
    static let exits: [ShowEnding] = [.prefixQuit, .terminate, .inputEnds, .appHangsUp, .readFails]

    // The picker a setup refusal opens: the app's message in the header,
    // Esc quitting, nothing listed yet.
    static var picker: WindowPicker {
        var picker = WindowPicker()
        picker.note(PickerNotice(text: ShowRig.refusal.message))
        return picker
    }

    // The page `picker` draws on a 24 × 80 terminal.
    static var page: String {
        PickerRig.screen(picker)
    }

    @Test(
        "after a frame, a setup refusal leaves the window for the picker with its message; Esc quits",
        arguments: [ShowOrigin.command, .picker])
    func refusalOpensPicker(origin: ShowOrigin) async throws {
        let fake = FakeLink([], then: .staysOpen)
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(over: fake, in: terminal)
        var state = await Help.showing(start, origin: origin, modes: ShowRig.kitty)

        try await flow.handleServerMessage(.error(ShowRig.refusal.keyed(.window(42))), &state)
        let left = state.shown == nil
        var end: ShowEnd?
        do throws(ShowEnd) {
            try await flow.read(Data(PickerSwitchTests.kittyEscape.utf8), &state)
        } catch {
            end = error
        }

        #expect(left)
        #expect(end == .quit)
        let writes = [FrameDrawing.deleteImages, Self.page]
        #expect(terminal.written == writes.map { Data($0.utf8) })
        #expect(await Launch.sent(fake, state) == [.hide(windowID: 42), .listRequest(1)])
        flow.stopTicker(&state)
    }

    // The page of a picker whose list the app refused for setup: the
    // message in place of the rows, and the header's own title.
    static var refusedPage: String {
        var refused = WindowPicker()
        refused.refused(ShowRig.refusal.message)
        return PickerRig.screen(refused)
    }

    @Test("after a setup refusal mid-show, a refused list shows the message once, in the rows")
    func refusedListOnce() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = await Help.showing(start)
        try await flow.handleServerMessage(.error(ShowRig.refusal.keyed(.window(42))), &state)

        try await flow.handleServerMessage(.error(ShowRig.refusal.keyed(.request(1))), &state)

        #expect(state.picker.notice == nil)
        #expect(terminal.written.last == Data(Self.refusedPage.utf8))
        #expect(Self.refusedPage.components(separatedBy: ShowRig.refusal.message).count == 2)
        flow.stopTicker(&state)
    }

    @Test("after a setup refusal mid-show, the list's arrival leaves none of it in the header")
    func listClearsNotice() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = await Help.showing(start)
        try await flow.handleServerMessage(.error(ShowRig.refusal.keyed(.window(42))), &state)

        try await flow.handleServerMessage(.listReply(1, PickerFlowTests.apps), &state)

        #expect(state.picker.notice == nil)
        let listed = PickerRig.screen(PickerRig.listing(PickerFlowTests.apps))
        #expect(terminal.written.last == Data(listed.utf8))
        #expect(!listed.contains(ShowRig.refusal.message))
        flow.stopTicker(&state)
    }

    // Unlike a setup refusal, the closed notice says something the list
    // doesn't: it lasts until a key.
    @Test("the closed notice outlasts a list answer until the next key")
    func closedNoticeOutlastsList() async throws {
        let (flow, start) = PickerRig.steps()
        var state = await Help.showing(start, modes: ShowRig.kitty)
        try await WindowFollowTests.close(flow, &state)
        try await flow.read(Data(PickerSwitchTests.kittyEscape.utf8), &state)

        try await flow.handleServerMessage(WindowFollowTests.listing([], answering: 1), &state)
        let kept = state.picker.notice
        // x, as a Kitty key event.
        try await flow.read(Data("\u{1B}[120;;120u".utf8), &state)

        #expect(kept == WindowPicker.closedNotice(ShowRig.title))
        #expect(state.picker.notice == nil)
        flow.stopTicker(&state)
    }

    @Test("the picker keeps asking while setup is unfinished and lists once it is done")
    func asksUntilDone() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(over: fake, in: terminal)
        var state = await Help.showing(start)
        try await flow.handleServerMessage(.error(ShowRig.refusal.keyed(.window(42))), &state)

        await state.inbox.post(.server(.error(ShowRig.refusal.keyed(.request(1)))))
        await state.inbox.post(.tick(state.tickToken))
        await state.inbox.post(.server(.error(ShowRig.refusal.keyed(.request(2)))))
        await state.inbox.post(.tick(state.tickToken))
        await state.inbox.post(.server(.listReply(3, PickerFlowTests.apps)))
        await state.inbox.post(.inputClosed)
        await PickerFlowTests.loop(flow, &state)

        let listed = PickerRig.screen(PickerRig.listing(PickerFlowTests.apps))
        let pages = [Self.page, Self.refusedPage, Self.refusedPage, listed]
        #expect(terminal.written == ([FrameDrawing.deleteImages] + pages).map { Data($0.utf8) })
        #expect(
            await Launch.sent(fake, state) == [
                .hide(windowID: 42), .listRequest(1), .listRequest(2), .listRequest(3),
            ])
        flow.stopTicker(&state)
    }

    @Test(
        "every exit from the picker a setup refusal opened restores the terminal once",
        arguments: exits)
    func exitsRestore(ending: ShowEnding) async {
        let rig = ShowRig()
        async let outcome = rig.run()
        await rig.showFrame(answer: ShowRig.ok)
        rig.link.push(.error(ShowRig.refusal.keyed(.window(42))))
        await rig.link.waitForSent { PickerRig.listRequests($0) == 2 }
        await rig.terminal.waitForWrites(6)

        ending.happen(in: rig)

        #expect(await outcome == ending.outcome)
        #expect(
            Array(rig.writtenText.dropFirst(4)) == [
                FrameDrawing.deleteImages, Self.page, ending.lastWrite,
            ])
        #expect(rig.terminal.restoreCount == 1)
        #expect(rig.link.closeCount == 1)
        // The window was left once; the cleanup hides nothing more.
        #expect(
            Array(rig.link.sent.dropFirst(ShowRig.openingSends)) == [
                .hide(windowID: 42), .listRequest(2),
            ])
    }
}
