import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

// Switching the pane between the picker and a window: Enter and Esc in
// the picker, prefix w over a window, and the app's errors.
@Suite("Picker switch: picker and window", .timeLimit(.minutes(1)))
struct PickerSwitchTests {
    typealias Loop = ShowFlowLoopTests
    typealias Errors = ShowFlowLoopTests.Errors

    // Safari's window GitHub (42), then Notes' window Groceries: Enter on
    // the first row shows window 42.
    static let apps = PickerFlowTests.apps

    // Clears the screen and draws window 42's title row in 80 columns:
    // what showing it from the picker writes first.
    static let titleWrite =
        TerminalControl.clearScreen + TerminalControl.titleRow(ShowRig.title, columns: 80)

    // The prefix, then w, in Kitty mode: Ctrl-] as a key event, from
    // ghostty-1.4.0-macos-kitty.tsv, row "prefix ctrl+], then tab, q and
    // space", then w (119) as that row sends q (113).
    static let kittyWindowsKeys = "\u{1B}[93;5u\u{1B}[119;;119u"

    // Esc in Kitty mode, which doesn't wait for the parser's idle timer.
    static let kittyEscape = "\u{1B}[27u"

    // The app refusing a list request. The CLI shows whatever text the app
    // sends, so tests use this rather than repeat the app's text.
    static let listRefusal = PickerFlowTests.refusal

    // The app refusing to show a window.
    static let showRefusal = ErrorReply(code: .notAllowed, message: "Remote viewing is off.")

    // The page of a picker over window 42, which Esc goes back to.
    static var backPage: String {
        var picker = WindowPicker()
        picker.returnWindow = ShowRig.window
        return PickerRig.screen(picker)
    }

    @Test("Enter shows the window and frames are drawn")
    func enterShows() async throws {
        let rig = PickerRig()
        async let outcome = rig.run()
        await Self.choose(in: rig)

        rig.link.push(.frame(Loop.frame(1)))
        await rig.terminal.waitForWrites(6)
        rig.terminal.type(ShowRig.quitKeys(.legacy))

        #expect(await outcome == ShowRig.quit)
        #expect(Array(rig.link.sent.dropFirst(3).prefix(1)) == [.show(ShowRig.pane)])
        #expect(
            Array(rig.terminal.written.dropFirst(4)) == [
                Data(Self.titleWrite.utf8), try Loop.drawing(Loop.frame(1)), Loop.leave,
            ])
    }

    @Test("prefix w hides the window and opens the picker")
    func prefixWOpensPicker() async {
        let rig = ShowRig()
        async let outcome = rig.run()
        await rig.showFrame(answer: ShowRig.ok)

        rig.terminal.type("\u{1D}w")
        await rig.terminal.waitForWrites(6)
        await rig.link.waitForSent { PickerRig.listRequests($0) == 2 }
        rig.terminal.type(ShowRig.quitKeys(.legacy))

        #expect(await outcome == ShowRig.quit)
        #expect(
            Array(rig.link.sent.dropFirst(ShowRig.openingSends)) == [
                .hide(windowID: 42), .listRequest(2),
            ])
        #expect(
            Array(rig.writtenText.dropFirst(4)) == [
                FrameDrawing.deleteImages, Self.backPage, ShowRig.leave,
            ])
        #expect(Self.backPage.contains(WindowPicker.backFooter))
    }

    @Test("Esc in that picker shows the window again")
    func escapeReturns() async throws {
        let rig = ShowRig()
        async let outcome = rig.run()
        await rig.showFrame()
        rig.terminal.type(Self.kittyWindowsKeys)
        await rig.terminal.waitForWrites(6)

        rig.terminal.type(Self.kittyEscape)
        await rig.link.waitForSent { $0.filter(ShowRig.isShow).count == 2 }
        rig.link.push(.frame(Loop.frame(2)))
        await rig.terminal.waitForWrites(8)
        rig.terminal.type(ShowRig.quitKeys(.kitty))

        #expect(await outcome == ShowRig.quit)
        #expect(
            Array(rig.terminal.written.dropFirst(6)) == [
                Data(Self.titleWrite.utf8), try Loop.drawing(Loop.frame(2)),
                Data(ShowRig.leaveKitty.utf8),
            ])
        // Once for prefix w, once as the run ends.
        #expect(rig.link.sent.filter { $0 == .hide(windowID: 42) }.count == 2)
    }

    // The window closes and the app opens no other: the session waits for
    // one (`WindowFollowTests`), and prefix w ends the wait at once. The
    // wait ending by itself is `WindowFollowTests.Wait`'s.
    @Test("prefix w ends the wait after a close: the picker with the closed notice")
    func closedNotice() async {
        let rig = PickerRig()
        async let outcome = rig.run()
        await Self.choose(in: rig)
        rig.link.push(.frame(Loop.frame(1)))
        await rig.terminal.waitForWrites(6)

        rig.link.push(.error(Errors.windowClosed.keyed(.window(42))))
        await rig.link.waitForSent { PickerRig.listRequests($0) == 2 }
        rig.terminal.type("\u{1D}w")
        await rig.terminal.waitForWrites(9)
        rig.terminal.type(ShowRig.quitKeys(.legacy))

        #expect(await outcome == ShowRig.quit)
        var picker = PickerRig.listing(Self.apps)
        picker.note(WindowPicker.closedNotice(ShowRig.title))
        let page = PickerRig.screen(picker)
        #expect(
            Array(rig.writtenText.dropFirst(6)) == [
                WindowFollowTests.closedRow, FrameDrawing.deleteImages, page, ShowRig.leave,
            ])
        #expect(page.contains(WindowPicker.quitFooter))
    }

    @Test("in sashwire show too, prefix w ends the wait after a close: the picker with the notice")
    func showToPicker() async {
        let rig = ShowRig()
        async let outcome = rig.run()
        await rig.showFrame(answer: ShowRig.ok)

        rig.link.push(.error(Errors.windowClosed.keyed(.window(42))))
        await rig.terminal.waitForWrites(5)
        rig.terminal.type("\u{1D}w")
        await rig.terminal.waitForWrites(7)
        rig.terminal.type(ShowRig.quitKeys(.legacy))

        #expect(await outcome == ShowRig.quit)
        var picker = WindowPicker()
        picker.note(WindowPicker.closedNotice(ShowRig.title))
        #expect(
            Array(rig.writtenText.dropFirst(4)) == [
                WindowFollowTests.closedRow, FrameDrawing.deleteImages, PickerRig.screen(picker),
                ShowRig.leave,
            ])
    }

    @Test("a frame of the hidden window isn't drawn over the picker")
    func staleFrameAfterHideIgnored() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = start
        await state.inbox.showFrames(of: [42])
        state.shown = ShownWindow(
            window: ShowRig.window, origin: .command,
            forwarder: InputForwarder(windowID: 42, keyboard: .legacy), pane: ShowRig.pane)
        state.shown?.lastFrame = Loop.frame(1)

        try await flow.read(Data("\u{1D}w".utf8), &state)
        await state.inbox.post(.frame(Loop.frame(2)))
        await state.inbox.post(.frame(Loop.frame(3)))
        await state.inbox.post(.inputClosed)
        await PickerFlowTests.loop(flow, &state)

        // A kept frame would have been replaced by the next.
        #expect(await state.inbox.counts.replaced == 0)
        let writes = [FrameDrawing.deleteImages, Self.backPage]
        #expect(terminal.written == writes.map { Data($0.utf8) })
        flow.stopTicker(&state)
    }

    @Test("quitting from a window that came from the picker hides it once")
    func quitHidesOnce() async {
        let rig = PickerRig()
        async let outcome = rig.run()
        await Self.choose(in: rig)
        rig.link.push(.frame(Loop.frame(1)))
        await rig.terminal.waitForWrites(6)

        rig.terminal.type(ShowRig.quitKeys(.legacy))

        #expect(await outcome == ShowRig.quit)
        #expect(
            rig.link.sent == PickerRig.openingSends + [.show(ShowRig.pane), .hide(windowID: 42)])
    }

    @Test("a window chosen in a terminal with no room for it keeps the picker with a notice")
    func tooSmallKeepsPicker() async {
        let short = TerminalWindowSize(rows: 2, columns: 80, pixelWidth: 800, pixelHeight: 40)
        let rig = PickerRig()
        async let outcome = rig.run()
        await rig.open()
        rig.link.push(.listReply(1, Self.apps))
        await rig.terminal.waitForWrites(4)
        rig.terminal.resize(to: .size(short))
        await rig.terminal.waitForWrites(5)

        rig.terminal.type("\r")
        await rig.terminal.waitForWrites(6)
        rig.terminal.type(ShowRig.quitKeys(.legacy))

        #expect(await outcome == ShowRig.quit)
        var picker = PickerRig.listing(Self.apps)
        picker.note(PickerNotice(text: WindowPicker.tooSmall))
        #expect(rig.writtenText.dropFirst(5).first == PickerRig.screen(picker, rows: 2))
        #expect(!rig.link.sent.contains(where: ShowRig.isShow))
    }

    @Test("Esc quits once a fresh list no longer has the window to go back to")
    func escapeQuitsAfterClose() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = start
        state.keys = PickerKeys(modes: ShowRig.kitty)
        try await flow.openPicker(notice: nil, returnTo: ShowRig.window, &state)
        let notes = [AppFixtures.notes(7, "Groceries")]

        await state.inbox.post(.server(.listReply(1, notes)))
        await state.inbox.post(.input(Data(Self.kittyEscape.utf8)))
        await state.inbox.post(.inputClosed)
        let end = await Self.end(of: flow, &state)

        #expect(end == .quit)
        let listed = PickerRig.screen(PickerRig.listing(notes))
        #expect(terminal.written == [Self.backPage, listed].map { Data($0.utf8) })
        #expect(listed.contains(WindowPicker.quitFooter))
        flow.stopTicker(&state)
    }

    // How the loop over what the inbox holds ends.
    static func end(of flow: ShowFlow, _ state: inout ShowState) async -> ShowEnd {
        do throws(ShowEnd) {
            try await flow.loop(&state)
        } catch {
            return error
        }
    }

    // Opens the picker in `rig`, lists `apps` and presses Enter on the
    // first row, window 42, then waits until the app was asked to show it:
    // by then five writes were made, the title row last.
    static func choose(in rig: PickerRig) async {
        await rig.open()
        rig.link.push(.listReply(1, apps))
        await rig.terminal.waitForWrites(4)
        rig.terminal.type("\r")
        await rig.link.waitForSent { $0.contains(where: ShowRig.isShow) }
    }
}

extension PickerSwitchTests {
    // The app refusing to show a window, before its first frame: the
    // picker stays when it chose the window; `sashwire show` ends.
    @Suite("Picker switch: refused shows", .timeLimit(.minutes(1)))
    struct Refusals {
        // Remote viewing off, and Screen Recording missing.
        static let refusals = [
            ErrorReply(code: .notAllowed, message: "Remote viewing is off."), ShowRig.refusal,
        ]

        @Test("a refused show keeps the picker with the app's message", arguments: refusals)
        func refusedShow(refusal: ErrorReply) async {
            let rig = PickerRig()
            async let outcome = rig.run()
            await PickerSwitchTests.choose(in: rig)

            rig.link.push(.error(refusal.keyed(.window(42))))
            await rig.terminal.waitForWrites(7)
            rig.terminal.type(ShowRig.quitKeys(.legacy))

            #expect(await outcome == ShowRig.quit)
            var picker = PickerRig.listing(PickerSwitchTests.apps)
            picker.note(PickerNotice(text: refusal.message))
            #expect(
                Array(rig.writtenText.dropFirst(5)) == [
                    FrameDrawing.deleteImages, PickerRig.screen(picker), ShowRig.leave,
                ])
        }

        @Test("a refused sashwire show at start still ends the run", arguments: refusals)
        func refusedAtStart(refusal: ErrorReply) async {
            let rig = ShowRig()
            async let outcome = rig.run()
            await rig.answerProbe()

            rig.link.push(.error(refusal.keyed(.window(42))))

            #expect(await outcome == ShowRig.failure(refusal.message))
            #expect(rig.writtenText == ShowFlowEntryTests.sessionWrites + [ShowRig.leave])
            #expect(rig.terminal.restoreCount == 1)
        }
    }
}

extension PickerSwitchTests {
    // An answer that comes while a window is shown can answer a list
    // request the picker sent before Enter: it names that request.
    @Suite("Picker switch: late answers", .timeLimit(.minutes(1)))
    struct LateAnswers {
        // The app's answers to prefix w's list request, the run's second:
        // the list, or a refusal.
        static let listAnswers: [Message] = [
            .listReply(2, PickerSwitchTests.apps),
            .error(PickerSwitchTests.listRefusal.keyed(.request(2))),
        ]

        @Test("an error answering a list request sent before Enter leaves the window shown")
        func lateListErrorAfterEnter() async throws {
            let rig = PickerRig()
            async let outcome = rig.run()
            await Self.chooseAgain(in: rig)

            rig.link.push(.error(PickerSwitchTests.listRefusal.keyed(.request(2))))
            rig.link.push(.frame(Loop.frame(2)))
            await rig.terminal.waitForWrites(10)
            rig.terminal.type(ShowRig.quitKeys(.legacy))

            #expect(await outcome == ShowRig.quit)
            #expect(
                Array(rig.terminal.written.dropFirst(8)) == [
                    Data(PickerSwitchTests.titleWrite.utf8), try Loop.drawing(Loop.frame(2)),
                    Loop.leave,
                ])
        }

        @Test(
            "after the list request's answer, the show's refusal brings the picker back with its message",
            arguments: listAnswers)
        func refusalAfterListAnswer(answer: Message) async {
            let rig = PickerRig()
            async let outcome = rig.run()
            await Self.chooseAgain(in: rig)

            rig.link.push(answer)
            rig.link.push(.error(PickerSwitchTests.showRefusal.keyed(.window(42))))
            await rig.terminal.waitForWrites(11)
            rig.terminal.type(ShowRig.quitKeys(.legacy))

            #expect(await outcome == ShowRig.quit)
            var picker = PickerRig.listing(PickerSwitchTests.apps)
            picker.note(PickerNotice(text: PickerSwitchTests.showRefusal.message))
            #expect(
                Array(rig.writtenText.dropFirst(9)) == [
                    FrameDrawing.deleteImages, PickerRig.screen(picker), ShowRig.leave,
                ])
        }

        // Shows window 42 from the picker and draws a frame, opens the
        // picker again with prefix w, whose list request the app doesn't
        // answer, and presses Enter on window 42 again. By then the app was
        // asked to show it twice, and nine writes were made, the title row
        // last.
        static func chooseAgain(in rig: PickerRig) async {
            await PickerSwitchTests.choose(in: rig)
            rig.link.push(.frame(Loop.frame(1)))
            await rig.terminal.waitForWrites(6)
            rig.terminal.type("\u{1D}w")
            await rig.link.waitForSent { PickerRig.listRequests($0) == 2 }
            rig.terminal.type("\r")
            await rig.link.waitForSent { $0.filter(ShowRig.isShow).count == 2 }
        }
    }
}
