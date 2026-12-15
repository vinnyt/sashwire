import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

extension AppSessionTests {
    // What bounds a launch and what cuts it short: an open that never
    // returns, a sleeper that fails, a process ID that names no process,
    // and the session ending before the launch has its answer.
    @Suite("App session: launch limits", .timeLimit(.minutes(1)))
    struct LaunchLimits {
        // Launch 1's answer: Notes couldn't start.
        static let couldNotStart = Message.error(
            SessionReplies.couldNotStart("Notes").keyed(.request(1)))

        // A session whose CLI asks to launch Notes, found in the scan, and
        // stays connected.
        static func rig(
            sleeper: FakePollSleeper = FakePollSleeper(.never),
            scanner: FakeAppScanner = FakeAppScanner([Fixtures.notesBundle]),
            launcher: FakeLauncher
        ) -> Rig {
            Rig(
                [.launch(1, Launch.notes)], then: .staysOpen, sleeper: sleeper, scanner: scanner,
                launcher: launcher)
        }

        // MARK: - The open

        // A first launch can wait at a prompt on the Mac that no one
        // answers. The open gets its own limit, timed by the session's
        // sleeper; then the app couldn't start, and the next launch goes
        // ahead.
        @Test("an open that never returns ends after the open limit; another launch can start")
        func openHangs() async {
            let sleeper = FakePollSleeper(.stepped)
            let rig = Self.rig(sleeper: sleeper, launcher: FakeLauncher(.hangs))
            async let served: Void = rig.session.run()
            await sleeper.waitForParks(1)
            #expect(sleeper.recorded == [LaunchRunner.openLimit])

            sleeper.advance()
            await rig.connection.waitForSent { $0.count == 2 }
            rig.connection.push(.launch(2, Launch.notes))
            await sleeper.waitForParks(2)
            await rig.launcher.waitForOpens(2)
            rig.connection.hangUp()
            await served

            #expect(rig.connection.sent == [.hello(.current), Self.couldNotStart])
            #expect(rig.launcher.opened == [Fixtures.notesBundle.url, Fixtures.notesBundle.url])
            #expect(sleeper.recorded == [LaunchRunner.openLimit, LaunchRunner.openLimit])
            #expect(rig.catalog.callCount == 0)
        }

        // Without a working sleeper the open can't be timed, so it isn't
        // waited for.
        @Test("an open whose limit can't be timed means the app couldn't start")
        func openLimitFails() async {
            let sleeper = FakePollSleeper(.failing)
            let rig = Self.rig(sleeper: sleeper, launcher: FakeLauncher(.hangs))

            await Launch.serve(rig, untilSent: 2)

            #expect(rig.connection.sent.last == Self.couldNotStart)
            #expect(sleeper.recorded == [LaunchRunner.openLimit])
        }

        // `NSWorkspace` gives -1 for a process it can't name.
        @Test(
            "a process ID that names no process means the app couldn't start",
            arguments: [Int32(-1), 0])
        func badPid(pid: Int32) async {
            let sleeper = FakePollSleeper(.immediate, holding: LaunchRunner.openLimit)
            let rig = Self.rig(sleeper: sleeper, launcher: FakeLauncher(.started(pid: pid)))

            await Launch.serve(rig, untilSent: 2)

            #expect(rig.connection.sent.last == Self.couldNotStart)
            #expect(rig.catalog.callCount == 0)
        }

        // MARK: - The window wait

        // A sleeper that fails can't time the wait, which ends as if used
        // up.
        @Test("a window wait whose sleep fails says the app has no window yet")
        func sleeperFailure() async {
            let sleeper = FakePollSleeper(.failing, holding: LaunchRunner.openLimit)
            let rig = Self.rig(sleeper: sleeper, launcher: FakeLauncher(.started(pid: 77)))

            await Launch.serve(rig, untilSent: 2)

            #expect(
                rig.connection.sent.last
                    == .error(SessionReplies.noWindowYet("Notes").keyed(.request(1))))
            #expect(sleeper.recorded == [LaunchRunner.openLimit, LaunchRunner.checkInterval])
            #expect(rig.catalog.callCount == 1)
        }

        // MARK: - The session ending

        @Test("the session ending during an open that never returns ends; nothing is sent")
        func endDuringHungOpen() async {
            let rig = Self.rig(launcher: FakeLauncher(.hangs))
            async let served: Void = rig.session.run()
            await rig.launcher.waitForOpens(1)

            rig.connection.hangUp()
            await served

            #expect(rig.connection.attempted == [.hello(.current)])
            #expect(rig.catalog.callCount == 0)
            #expect(rig.log.events == [.started, .ended(.peerClosed)])
        }

        // The scan doesn't watch for cancellation; what follows it must.
        @Test("the session ending during the scan opens nothing and sends nothing")
        func endDuringScan() async {
            let gate = Gate(.held)
            let rig = Self.rig(
                scanner: FakeAppScanner([Fixtures.notesBundle], gate: gate),
                launcher: FakeLauncher(.started(pid: 77)))
            async let served: Void = rig.session.run()
            await gate.waitForArrivals(1)

            rig.connection.hangUp()
            await served

            #expect(rig.connection.attempted == [.hello(.current)])
            #expect(rig.launcher.opened.isEmpty)
            #expect(rig.catalog.callCount == 0)
        }
    }
}
