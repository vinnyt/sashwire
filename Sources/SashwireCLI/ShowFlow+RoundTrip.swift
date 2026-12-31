import Foundation
import SashwireCore

// Timing the way to the terminal and back. Over SSH, the client may hold
// what the terminal sends, keys included, to hide typing rhythm (OpenSSH's
// ObscureKeystrokeTiming); the round trip shows that delay, which no
// other timing can see.
//
//     key sent to app -> loop turn ends -> (random lead) -> FrameOutput
//         writes status question 1 after any write under way, then
//         question 2 -> answers read: question 1's round trip
extension ShowFlow {
    /// Asks the terminal for its status twice after a key went to the
    /// app, when the probe allows, after a lead from `questionLead`,
    /// without waiting for the lead or the questions' writes. Question
    /// 1's answer can still wait behind frame bytes SSH or the terminal
    /// hasn't taken yet; that counts in the round trip.
    func askRoundTrip(_ state: inout ShowState) async {
        state.roundTrip.wrote(await output.takeAsked())
        let now = stopwatch.now()
        guard state.roundTrip.mayAsk(at: now) else {
            return
        }

        state.roundTrip.asked(at: now)
        await output.askPair(
            Data(TerminalControl.statusQuery.utf8), lead: questionLead.next(),
            holding: state.inbox)
    }

    /// `inputs` without their status reports, each taken as the answer to
    /// the oldest question out, if any, as of when its read returned. A
    /// question 1's round trip goes into the timings, and so does the gap
    /// between a pair's answers, unless its questions were late.
    func takeStatusReports(_ inputs: [TerminalInput], _ state: inout ShowState) async
        -> [TerminalInput]
    {
        guard inputs.contains(.statusReport) else {
            return inputs
        }

        state.roundTrip.wrote(await output.takeAsked())
        return inputs.filter { input in
            guard input == .statusReport else {
                return true
            }

            let reading = state.roundTrip.answered(at: state.eventPostedAt)
            switch reading {
            case .roundTrip(let trip):
                state.timings.roundTrip(trip)
            case .pair(let gap) where gap.questions < PairGap.lateQuestions:
                state.timings.pairGap(gap.answers)
            case .pair, nil:
                break
            }
            return false
        }
    }
}
