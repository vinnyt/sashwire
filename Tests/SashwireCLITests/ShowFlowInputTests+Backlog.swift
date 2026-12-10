import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

extension ShowFlowInputTests {
    // Input while the app has stopped reading: the show never waits for
    // it, and what was queued arrives once it reads again.
    @Suite("Show flow: input while the app isn't reading", .timeLimit(.minutes(1)))
    struct Backlog {
        @Test("an app that stopped reading never holds up typing or quitting")
        func stalledAppStillQuits() async {
            let rig = Rig(sending: .heldAfter(Rig.openingSends))
            async let outcome = rig.run()
            await rig.showFrame()

            rig.terminal.type("\u{1B}[97;;97u\u{1B}[97;1:3u")
            await rig.link.waitForAttempted { $0.count == Rig.openingSends + 1 }
            rig.terminal.type(String(repeating: "\u{1B}[98;;98u\u{1B}[98;1:3u", count: 10))
            rig.terminal.type(Rig.quitKeys(.kitty))

            #expect(await outcome == Rig.quit)
            #expect(rig.writtenText.last == Rig.leaveKitty)
            #expect(rig.terminal.restoreCount == 1)
            #expect(rig.link.closeCount == 1)
            #expect(rig.inputsSent.isEmpty)
            #expect(!rig.link.attempted.contains(.hide(windowID: 42)))
        }

        // The paste comes in one read, then a lone ESC once the paste
        // guard's window is over, or the guard would drop it: the ESC's
        // idle timer starts once the whole paste is queued, so the app reads
        // only after.
        @Test(
            "a whole paste typed while the app isn't reading arrives once it reads, each down then up"
        )
        func wholePasteQueued() async {
            let timeouts = Gate(.held)
            let rig = Rig(
                sending: .heldAfter(Rig.openingSends), sleeper: Rig.sleeper(.held(timeouts)))
            async let outcome = rig.run()
            await rig.showFrame(answer: Rig.ok)
            let count = InputForwarder.maxPasteCharacters

            rig.terminal.type("\u{1B}[200~" + String(repeating: "a", count: count) + "\u{1B}[201~")
            // Its first key is tried only once the paste's read is stamped.
            await rig.link.waitForAttempted { $0.count > Rig.openingSends }
            rig.stopwatch.advance(by: PasteGuard.window)
            rig.terminal.type("\u{1B}")
            // The probe's timeout, then the ESC's idle timer.
            await timeouts.waitForArrivals(2)
            rig.link.releaseSends()
            timeouts.release()
            await rig.link.waitForSent { $0.count == Rig.openingSends + 2 * count + 2 }
            rig.terminal.type(Rig.quitKeys(.legacy))

            #expect(await outcome == Rig.quit)
            let pasted = Array(repeating: ShowFlowInputTests.stroke(0x00, "a"), count: count)
                .joined()
            #expect(rig.inputsSent == Array(pasted) + ShowFlowInputTests.stroke(0x35))
        }
    }
}
