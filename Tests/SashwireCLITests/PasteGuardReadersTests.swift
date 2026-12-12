import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias AfterPaste = ShowFlowInputTests.AfterPaste

// The paste guard (CAS-99) in each reader of the terminal's input, not
// only the shown window's: right behind a paste's end, keys that would
// act do nothing. Each read is stamped as the loop stamps it.
@Suite("Paste guard: every reader", .timeLimit(.minutes(1)))
struct PasteGuardReadersTests {
    // A paste of `saf`, which finds Safari's window 42 in the picker. Its
    // own text ends it, so its rest is read as input.
    static let pastedSaf = "\u{1B}[200~saf\u{1B}[201~"

    @Test(
        "in the picker, Return right after a paste's end doesn't choose; once the guard is over it does",
        arguments: [(ShowRig.legacy, "\r"), (ShowRig.kitty, "\u{1B}[13u")]
    )
    func pickerReturn(modes: InputModes, key: String) async throws {
        let (flow, start) = PickerRig.steps()
        var state = start
        state.modes = modes
        state.keys = PickerKeys(modes: modes)
        try await flow.enterWindowList(&state)
        try await flow.handlePickerMessage(.listReply(1, PickerFlowTests.apps), &state)

        try await AfterPaste.read(Self.pastedSaf + key, at: 0, flow, &state)
        let stayed = state.shown == nil
        try await AfterPaste.read(key, at: 50, flow, &state)

        #expect(stayed)
        #expect(state.shown?.window.window.id == 42)
        flow.stopTicker(&state)
    }

    // A paste's rest can forge the probe's answer, so detection ends in
    // it and the loop takes what follows; or it can hold Ctrl-C, which
    // quits while the terminal is probed. Legacy keys: the input closes
    // after it, before window 42's first frame.
    @Test(
        "while the terminal is probed, keys right after a paste's end don't quit",
        arguments: [
            AfterPaste.endedEarly + ShowRig.ok + ShowRig.quitKeys(.legacy),
            AfterPaste.endedEarly + "\u{3}" + ShowRig.ok,
        ]
    )
    func detection(typed: String) async {
        let (flow, start) = ShowRig.steps()
        var state = start
        await state.inbox.post(.input(Data(typed.utf8)))
        await state.inbox.post(.inputClosed)

        var end: ShowEnd?
        do throws(ShowEnd) {
            let detected = try await flow.detect(ShowRig.fullSize, &state)
            state = await HelpTests.showing(state, modes: detected.modes, frame: nil)
            try await flow.loop(&state)
        } catch {
            end = error
        }

        #expect(end == .ended)
    }

    // The probe's leftover can go to the picker, where Return chooses: the
    // probe judges its reads as the picker's. Here the paste's rest forges
    // DA1, then presses Return; the picker lists window 42 by then.
    @Test("while the terminal is probed, Return right after a paste's end chooses nothing")
    func detectionReturn() async {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = start
        let typed = AfterPaste.endedEarly + ShowRig.ok + "\r"
        await state.inbox.post(.input(Data(typed.utf8)))
        await state.inbox.post(.inputClosed)

        var end: ShowEnd?
        do throws(ShowEnd) {
            _ = try await flow.detect(ShowRig.fullSize, &state)
            try await flow.enterWindowList(&state)
            try await flow.handlePickerMessage(.listReply(1, PickerFlowTests.apps), &state)
            try await flow.loop(&state)
        } catch {
            end = error
        }

        let sent = await LaunchListFlowTests.sent(fake, state)
        #expect(end == .ended)
        #expect(!sent.contains(where: ShowRig.isShow))
        flow.stopTicker(&state)
    }

    // In the picker the help's next key closes it, and Ctrl-C quits.
    @Test(
        "with the help open, Esc, Return or Ctrl-C right after a paste's end does nothing; later it does",
        arguments: [
            (HelpTests.kittyEscape, nil), ("\u{1B}[13u", nil),
            (HelpTests.kittyInterrupt, ShowEnd.quit),
        ]
    )
    func help(key: String, late: ShowEnd?) async {
        let (flow, start) = PickerRig.steps()
        var state = start
        state.modes = ShowRig.kitty
        state.keys = PickerKeys(modes: ShowRig.kitty)
        let opened = await Self.end(reading: HelpTests.kittyHelpKeys, at: 0, flow, &state)

        let early = await Self.end(reading: AfterPaste.endedEarly + key, at: 0, flow, &state)
        let stayed = state.helpOpen
        let later = await Self.end(reading: key, at: 50, flow, &state)

        #expect(opened == nil)
        #expect(early == nil)
        #expect(stayed)
        #expect(later == late)
        if late == nil {
            #expect(!state.helpOpen)
        }
    }

    // While waiting for the app's new window, Esc and prefix w open the
    // picker; Ctrl-C and prefix q quit.
    @Test(
        "waiting for a new window, its keys right after a paste's end do nothing; later they do",
        arguments: [
            (ShowRig.kitty, HelpTests.kittyEscape, nil), (ShowRig.legacy, "\u{1D}w", nil),
            (ShowRig.legacy, "\u{3}", ShowEnd.quit), (ShowRig.legacy, "\u{1D}q", .quit),
        ]
    )
    func follow(modes: InputModes, keys: String, late: ShowEnd?) async throws {
        let (flow, start) = PickerRig.steps()
        var state = await HelpTests.showing(start, modes: modes)
        try await WindowFollowTests.close(flow, &state)

        let early = await Self.end(reading: AfterPaste.endedEarly + keys, at: 0, flow, &state)
        let waiting = state.shown?.follow != nil
        let later = await Self.end(reading: keys, at: 50, flow, &state)

        #expect(early == nil)
        #expect(waiting)
        #expect(later == late)
        if late == nil {
            #expect(state.shown == nil)
        }
        flow.stopTicker(&state)
    }

    // Before the first frame of a window chosen in the picker, Esc goes
    // back to the picker and Ctrl-C quits.
    @Test(
        "before a window's first frame, Esc or Ctrl-C right after a paste's end does nothing; later it does",
        arguments: [(HelpTests.kittyEscape, nil), (HelpTests.kittyInterrupt, ShowEnd.quit)]
    )
    func beforeFirstFrame(key: String, late: ShowEnd?) async {
        let (flow, start) = PickerRig.steps()
        var state = await HelpTests.showing(
            start, origin: .picker, modes: ShowRig.kitty, frame: nil)

        let early = await Self.end(reading: AfterPaste.endedEarly + key, at: 0, flow, &state)
        let kept = state.shown != nil
        let later = await Self.end(reading: key, at: 50, flow, &state)

        #expect(early == nil)
        #expect(kept)
        #expect(later == late)
        if late == nil {
            #expect(state.shown == nil)
        }
        flow.stopTicker(&state)
    }

    // Reads `text` as the loop does a read that arrived `milliseconds`
    // into the show; the end it threw, if any.
    static func end(
        reading text: String, at milliseconds: Int, _ flow: ShowFlow, _ state: inout ShowState
    ) async -> ShowEnd? {
        do throws(ShowEnd) {
            try await AfterPaste.read(text, at: milliseconds, flow, &state)
            return nil
        } catch {
            return error
        }
    }
}
