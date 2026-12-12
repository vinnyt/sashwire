import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias Flow = LaunchListFlowTests

extension LaunchListFlowTests {
    // The app's answers to the launch list's requests: a refused list, a
    // setup refusal, a reopened list, answers that come late or out of
    // place, and a window with no room.
    @Suite("Launch list flow: answers", .timeLimit(.minutes(1)))
    struct Answers {
        // The app refusing the apps list.
        static let refusal = ErrorReply(code: .permissionMissing, message: "Recording is off.")

        // A refusal standing for the app's `setupNeeded`: its code, and
        // text as long, so it is cut to the terminal's 80 columns.
        static let setupNeeded = ErrorReply(
            code: .permissionMissing,
            message: "Setup isn't finished at the Mac yet. Grant what it asks for there (its "
                + "window is open), then try once more.")

        // A launch's late answers: the window, or a failure.
        static let lateAnswers: [Message] = [
            .launchReply(2, Flow.started), .error(Flow.failure.keyed(.request(2))),
        ]

        // The app's answers to an apps request: the apps, or a refusal.
        static let appsAnswers: [Message] = [
            .appsReply(2, Flow.installed), .error(refusal.keyed(.request(2))),
        ]

        @Test("a refused apps list shows the app's message")
        func appsRefused() async throws {
            let fake = FakeLink([], then: .staysOpen)
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = Flow.steps(over: fake, in: terminal)
            var state = start
            try await flow.openLaunchList(&state)

            await state.inbox.post(.server(.error(Self.refusal.keyed(.request(1)))))
            await state.inbox.post(.inputClosed)
            await PickerFlowTests.loop(flow, &state)

            var refused = LaunchPicker()
            refused.refused(Self.refusal.message)
            let pages = [Flow.screen(LaunchPicker()), Flow.screen(refused)]
            #expect(terminal.written == pages.map { Data($0.utf8) })
            #expect(pages[1].contains(Self.refusal.message))
        }

        @Test("a setup refusal is the launch list's notice, and the session goes on")
        func setupRefusal() async throws {
            let fake = FakeLink([], then: .staysOpen)
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = Flow.steps(over: fake, in: terminal)
            var state = start
            try await Flow.openListed(flow, &state)

            // The loop ends at the end of input, not at the refusal.
            await Flow.type(Flow.enter, state)
            await state.inbox.post(.server(.error(Self.setupNeeded.keyed(.request(2)))))
            await Flow.type(Flow.down, state)
            await state.inbox.post(.inputClosed)
            await PickerFlowTests.loop(flow, &state)

            var failed = Flow.starting
            failed.failed(Self.setupNeeded.message)
            var moved = failed
            _ = moved.handle(.move(1), terminalRows: 24)
            let pages = [Flow.screen(failed), Flow.screen(moved)]
            #expect(Array(terminal.written.suffix(2)) == pages.map { Data($0.utf8) })
            #expect(pages[0].contains(String(Self.setupNeeded.message.prefix(40))))
            #expect(!pages[0].contains(Self.setupNeeded.message))
            #expect(state.launcher?.status == .listed)
            #expect(await Flow.sent(fake, state) == [.appsRequest(1), Flow.launchNotes(2)])
        }

        @Test("Launch… after Esc during a start opens a fresh list")
        func freshAfterEscape() async throws {
            let fake = FakeLink([], then: .staysOpen)
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = Flow.steps(over: fake, in: terminal)
            var state = start
            try await Flow.openListed(flow, &state)

            // Enter on Notes, Esc, Enter on Launch…; the launch's late
            // answer lets the held requests go, and their answers come.
            await Flow.type(Flow.enter, state)
            await Flow.type(Flow.escape, state)
            await Flow.type(Flow.enter, state)
            await state.inbox.post(.server(.launchReply(2, Flow.started)))
            await state.inbox.post(.server(.listReply(3, PickerFlowTests.apps)))
            await state.inbox.post(.server(.appsReply(4, Flow.installed)))
            await Flow.type(Flow.enter, state)
            await state.inbox.post(.inputClosed)
            await PickerFlowTests.loop(flow, &state)

            #expect(state.shown == nil)
            let pages = [
                Flow.screen(LaunchPicker()), Flow.screen(Flow.listed), Flow.screen(Flow.starting),
            ]
            #expect(Array(terminal.written.suffix(3)) == pages.map { Data($0.utf8) })
            #expect(
                await Flow.sent(fake, state) == [
                    .appsRequest(1), Flow.launchNotes(2), .listRequest(3), .appsRequest(4),
                    Flow.launchNotes(5),
                ])
        }

        @Test(
            "a launch's late answer while a window is shown is dropped, and what it held goes out",
            arguments: lateAnswers)
        func lateAnswerUnderWindow(answer: Message) async throws {
            let fake = FakeLink([], then: .staysOpen)
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = Flow.steps(over: fake, in: terminal)
            var state = start
            state.picker.listed(PickerSwitchTests.apps)
            try await Flow.openListed(flow, &state)

            // Enter on Notes, Esc back to the window list, whose list
            // request is held, then Enter on its first row, window 42,
            // whose show is held behind it.
            await Flow.type(Flow.enter, state)
            await Flow.type(Flow.escape, state)
            await Flow.type(Flow.enter, state)
            await state.inbox.post(.server(answer))
            await state.inbox.post(.inputClosed)
            await PickerFlowTests.loop(flow, &state)

            #expect(state.shown?.window == ShowRig.window)
            #expect(terminal.written.last == Data(PickerSwitchTests.titleWrite.utf8))
            #expect(
                await Flow.sent(fake, state) == [
                    .appsRequest(1), Flow.launchNotes(2), .listRequest(3), .show(ShowRig.pane),
                ])
        }

        @Test(
            "an apps answer that comes while an app starts leaves it starting",
            arguments: appsAnswers)
        func appsAnswerWhileStarting(answer: Message) async throws {
            let fake = FakeLink([], then: .staysOpen)
            let (flow, start) = Flow.steps(over: fake, in: FakeTerminal(.size(ShowRig.fullSize)))
            var state = start
            try await Flow.openListed(flow, &state)

            // An apps request still out when Enter starts Notes: its
            // answer comes first.
            await flow.ask(.apps, &state)
            await Flow.type(Flow.enter, state)
            await state.inbox.post(.server(answer))
            await state.inbox.post(.server(.launchReply(3, Flow.started)))
            await state.inbox.post(.inputClosed)
            await PickerFlowTests.loop(flow, &state)

            #expect(state.shown?.window.window.id == 7)
            #expect(
                await Flow.sent(fake, state) == [
                    .appsRequest(1), .appsRequest(2), Flow.launchNotes(3), .show(Flow.notesPane),
                ])
        }

        @Test("a started app's window with no room keeps the launch list, with the notice")
        func startedWithNoRoom() async throws {
            let fake = FakeLink([], then: .staysOpen)
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = Flow.steps(over: fake, in: terminal)
            var state = start
            state.terminal = TerminalSize(columns: 80, rows: 2, cellWidth: 10, cellHeight: 20)
            try await Flow.openListed(flow, &state)

            await Flow.type(Flow.enter, state)
            await state.inbox.post(.server(.launchReply(2, Flow.started)))
            await state.inbox.post(.inputClosed)
            await PickerFlowTests.loop(flow, &state)

            var failed = Flow.starting
            failed.failed(WindowPicker.tooSmall)
            #expect(terminal.written.last == Data(Flow.screen(failed, rows: 2).utf8))
            #expect(state.shown == nil)
            #expect(state.launcher?.status == .listed)
            #expect(await Flow.sent(fake, state) == [.appsRequest(1), Flow.launchNotes(2)])
        }

        @Test("a resize redraws the launch list")
        func resizeRedraws() async throws {
            let short = TerminalWindowSize(rows: 3, columns: 80, pixelWidth: 800, pixelHeight: 60)
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let (flow, start) = Flow.steps(over: FakeLink([], then: .staysOpen), in: terminal)
            var state = start
            try await Flow.openListed(flow, &state)

            terminal.resize(to: .size(short))
            await state.inbox.post(.signal(.resize))
            await state.inbox.post(.inputClosed)
            await PickerFlowTests.loop(flow, &state)

            #expect(terminal.written.last == Data(Flow.screen(Flow.listed, rows: 3).utf8))
        }
    }
}
