import Foundation
import SashwireCore
import Testing

@testable import SashwireCLI

@Suite("Show flow: events that end the show", .timeLimit(.minutes(1)))
struct ShowFlowEndTests {
    static let frame = Frame(
        windowID: 42, sequence: 1, width: 1, height: 1, bytesPerRow: 4, dirtyRects: [],
        pixels: Data(count: 4))

    static let status = Status(
        remoteViewing: .allowed, screenRecording: .granted, accessibility: .granted)

    static let windowClosed = ErrorReply(code: .noSuchWindow, message: "The window was closed.")

    @Test(
        "a terminate signal or the end of input ends the show; the app closing or the link failing is an error",
        arguments: [
            (ShowEvent.signal(.terminate), ShowEnd.ended),
            (.inputClosed, .ended),
            (.serverClosed, .failed(.serverClosed)),
            (.linkFailed(.connectionLost), .failed(.connectionLost)),
            (.linkFailed(.terminalLost), .failed(.terminalLost)),
            (.linkFailed(.server(windowClosed)), .failed(.server(windowClosed))),
        ] as [(ShowEvent, ShowEnd)]
    )
    func endingEvents(event: ShowEvent, end: ShowEnd) {
        #expect(ShowFlow.end(for: event) == end)
    }

    // Keys, even q, are the loop's to read, and `handleServerError`
    // decides which error replies end the show: `end(for:)` only maps
    // events that end it whatever was typed.
    @Test(
        "keys, frames, resizes, other messages, timeouts and ticks don't end the show by themselves",
        arguments: [
            ShowEvent.input(Data("x".utf8)), .input(Data("q".utf8)), .frame(frame),
            .signal(.resize), .server(.status(status)), .server(.listReply(1, [])), .timeout,
            .inputIdle(1), .server(.error(ShowRig.refusal)), .tick(1),
        ]
    )
    func otherEvents(event: ShowEvent) {
        #expect(ShowFlow.end(for: event) == nil)
    }

    // Only the cleanup closes the inbox, so these call the steps
    // themselves rather than leave it to a race.
    @Test("an inbox closed during detection ends the show")
    func inboxClosedDuringDetection() async {
        let (flow, start) = ShowRig.steps()
        var state = start
        await state.inbox.close()

        do throws(ShowEnd) {
            _ = try await flow.detect(ShowRig.fullSize, &state)
            Issue.record("detection returned")
        } catch {
            #expect(error == .ended)
        }
    }

    @Test("an inbox closed while the window is shown ends the show")
    func inboxClosedWhileShowing() async {
        let (flow, start) = ShowRig.steps()
        var state = start
        await state.inbox.close()

        do throws(ShowEnd) {
            try await flow.loop(&state)
        } catch {
            #expect(error == .ended)
        }
    }

    // Kitty modifiers are 1 + their bits: Caps Lock is 64, Num Lock 128.
    @Test(
        "during detection Ctrl-C going down quits, with Caps Lock or Num Lock on too; other keys don't",
        arguments: [
            ("\u{3}", true),
            ("\u{1B}[99;5u", true),
            ("\u{1B}[99;69u", true),
            ("\u{1B}[99;133u", true),
            ("\u{1B}[99;5:3u", false),
            ("\u{1B}[99;7u", false),
            ("\u{1B}[99;9u", false),
            ("\u{1B}[113;;113u", false),
            ("q", false),
        ] as [(String, Bool)]
    )
    func interruptKeys(bytes: String, interrupts: Bool) throws {
        var parser = TerminalInputParser()
        let input = try #require(parser.feed(Data(bytes.utf8)).first)

        #expect(ShowFlow.isInterrupt(input) == interrupts)
    }
}
