import Foundation
import SashwireCore

// Timing the way to the terminal and back. Over SSH, the client may hold
// what the terminal sends, keys included, to hide typing rhythm (OpenSSH's
// ObscureKeystrokeTiming); the round trip shows that delay, which no
// other timing can see.
//
//     key sent to app -> loop turn ends -> FrameOutput writes the status
//         question after any write under way -> answer read: round trip
extension ShowFlow {
    /// Asks the terminal for its status after a key went to the app, when
    /// the probe allows, without waiting for the question's write. Its
    /// answer can still wait behind frame bytes SSH or the terminal hasn't
    /// taken yet; that counts in the round trip.
    func askRoundTrip(_ state: inout ShowState) async {
        state.roundTrip.wrote(await output.takeAsked())
        let now = stopwatch.now()
        guard state.roundTrip.mayAsk(at: now) else {
            return
        }

        state.roundTrip.asked(at: now)
        await output.ask(Data(TerminalControl.statusQuery.utf8), holding: state.inbox)
    }

    /// `inputs` without their status reports, each timed as the answer to
    /// the oldest question out, if any, as of when its read reached the
    /// inbox.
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

            if let trip = state.roundTrip.answered(at: state.eventPostedAt) {
                state.timings.roundTrip(trip)
            }
            return false
        }
    }
}
