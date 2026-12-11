import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore
@testable import SashwireCLI

// The CLI's limit on each of the app's answers, against an `AppSession`
// over a real socket pair, as in `EndToEndTests`.
@Suite("End to end: answer limit", .timeLimit(.minutes(1)))
struct AnswerLimitEndToEndTests {
    typealias Rig = EndToEndRig

    // Notes' bundle in /System/Applications, as the scanner reads it.
    static let notesBundle = ScannedBundle(
        folder: .system, fileName: "Notes.app",
        url: URL(filePath: "/System/Applications/Notes.app"), bundleID: "com.apple.Notes",
        displayName: "Notes", bundleName: "Notes")

    @Test("the CLI waits for each answer longer than the app's longest launch takes")
    func limitAboveLaunch() {
        let launch = LaunchRunner.openLimit + LaunchRunner.checkInterval * LaunchRunner.checkLimit

        #expect(launch == .seconds(20))
        #expect(AnswerLimit.duration > launch)
    }

    // The app never answers the launch: its launcher hangs, and its own
    // limit's sleep never ends. A read of a real socket ends only when the
    // socket is closed, which the CLI's limit does.
    @Test("sashwire launch gives up on an app that doesn't answer in time")
    func launchUnanswered() async {
        let rig = Rig(bundles: [Self.notesBundle], launcher: FakeLauncher(.hangs))
        let answerTimer = FakeSleeper(.stepped)
        async let outcome = rig.run(["launch", "Notes"], answerTimer: answerTimer)

        await rig.launcher.waitForOpens(1)
        // The limit's sleeps for the hello, the installed apps and the
        // launch; stepping the last runs its time out.
        await answerTimer.waitForParks(3)
        answerTimer.advance()

        #expect(await outcome == CLIRunner.outcome(for: .noAnswer))
        await rig.transport.finish()
        #expect(rig.terminal.calls.isEmpty)
    }
}
