import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

// While the setup window is open, the coordinator reads the permissions
// again and again, probes Remote Login until it is on, and shows what
// changed.
//
// A tick is `sleeper.advance()`, then `waitForPark()`: the poll has done
// all it does before its next sleep. Every test opens the window at launch
// with Screen Recording missing, unless it says otherwise.
@MainActor
@Suite("Setup coordinator: polling", .timeLimit(.minutes(1)))
struct SetupCoordinatorPollingTests {
    typealias Rig = SetupRig

    // System Settings' window, in window-list space (top-left origin,
    // y down).
    static let settingsWindow = Rig.Fixtures.rect(200, 75, 715, 600)

    // Right of that window, top-aligned, in AppKit space (bottom-left
    // origin, y up).
    static let besideSettings = Point(x: 927, y: 665)

    // Lets the poll's sleep end, then waits until it sleeps again.
    private static func tick(_ rig: Rig) async {
        rig.sleeper.advance()
        await rig.sleeper.waitForPark()
    }

    // A rig whose window opened at launch on the Screen Recording step,
    // with the drag helper shown beside it for that step.
    private static func helperShown() async -> Rig {
        let rig = Rig(screenRecording: .denied)
        await rig.coordinator.launched()
        rig.window.send(.chose(.openSettings(.screenRecording)))
        return rig
    }

    // MARK: - Reading

    // So a grant ticks off, and the window makes way, almost at once.
    @Test("on a permission's step the permissions are read four times a second")
    func pollsPermissionStepsQuickly() async {
        let quick = Duration.milliseconds(250)
        let screen = Rig(screenRecording: .denied)
        let control = Rig(accessibility: .denied, input: .available)

        for rig in [screen, control] {
            await rig.coordinator.launched()
            await Self.tick(rig)

            #expect(rig.sleeper.recorded == [quick, quick])
        }
    }

    @Test("on the other steps the permissions are read once a second")
    func pollsOtherStepsEverySecond() async {
        let rig = Rig()
        await rig.coordinator.openFromMenu()

        await Self.tick(rig)

        #expect(rig.sleeper.recorded == [.seconds(1), .seconds(1)])
    }

    @Test("a Screen Recording grant shows on the next poll, which brings Reopen to the front")
    func grantTicksOffOnNextPoll() async {
        let rig = Rig(screenRecording: .denied)
        await rig.coordinator.launched()
        rig.permissions.set(.screenRecording, .granted)

        await Self.tick(rig)

        #expect(rig.window.presented.last?.focus == .front)
        #expect(rig.presentedStep == .reopen)
    }

    @Test("a poll that finds nothing changed leaves the window alone")
    func unchangedPageNotRedrawn() async {
        let rig = Rig(screenRecording: .denied)
        await rig.coordinator.launched()
        let presented = rig.window.presented.count
        let updates = rig.window.updates.count

        await Self.tick(rig)

        #expect(rig.window.presented.count == presented)
        #expect(rig.window.updates.count == updates)
    }

    @Test("a row that changes while the step stays updates the window in place")
    func rowChangeUpdatesInPlace() async {
        let rig = Rig(screenRecording: .denied, probes: [.notAccepted, .accepted])
        await rig.coordinator.launched()

        await Self.tick(rig)

        let rows = rig.window.updates.last?.rows ?? []
        #expect(rows.first { $0.step == .remoteLogin }?.mark == .done)
        #expect(rig.window.presented.count == 1)
    }

    @Test("an Accessibility grant ticks off live")
    func accessibilityTicksOffLive() async {
        let rig = Rig(accessibility: .denied, input: .available)
        await rig.coordinator.launched()
        rig.permissions.set(.accessibility, .granted)

        await Self.tick(rig)

        #expect(rig.presentedStep == .remoteLogin)
    }

    @Test("a permission revoked while the window is open brings its step to the front")
    func revokeWhileOpenShowsStepAgain() async {
        let rig = Rig()
        await rig.coordinator.openFromMenu()
        rig.permissions.set(.screenRecording, .denied)

        await Self.tick(rig)

        #expect(rig.window.presented.last?.focus == .front)
        #expect(rig.presentedStep == .screenRecording)
    }

    // MARK: - Remote Login

    @Test("each poll probes Remote Login until it accepts")
    func remoteLoginProbedUntilOn() async {
        let rig = Rig(screenRecording: .denied, probes: [.notAccepted, .notAccepted, .accepted])
        await rig.coordinator.launched()

        await Self.tick(rig)
        await Self.tick(rig)
        await Self.tick(rig)

        #expect(rig.system.calls == [.probe, .probe, .probe])
    }

    @Test("a skipped Remote Login is never probed")
    func skippedRemoteLoginNotProbed() async {
        let record = SetupRecord(deferred: [.remoteLogin], progress: .idle, awaiting: [])
        let rig = Rig(screenRecording: .denied, record: record)
        await rig.coordinator.launched()

        await Self.tick(rig)
        await Self.tick(rig)

        #expect(rig.system.calls == [])
    }

    // MARK: - Drag helper

    @Test("the drag helper follows System Settings while the page stays the same")
    func helperFollowsSettings() async {
        let rig = await Self.helperShown()
        rig.finder.set(.open([Self.settingsWindow]))
        let updates = rig.window.updates.count

        await Self.tick(rig)

        #expect(rig.helper.moves == [Self.besideSettings])
        #expect(rig.window.updates.count == updates)
    }

    @Test("the drag helper closes once its permission reads granted")
    func helperClosesOnGrant() async {
        let rig = await Self.helperShown()
        rig.finder.set(.open([Self.settingsWindow]))
        await Self.tick(rig)
        rig.permissions.set(.screenRecording, .granted)

        await Self.tick(rig)

        #expect(rig.helper.closeCount == 1)
    }

    // MARK: - One poll, and stopping it

    // A CLI that retries while the window is open.
    @Test("an open while the window is open starts no second poll")
    func secondOpenStartsNoPoll() async {
        let rig = Rig(screenRecording: .denied)
        await rig.coordinator.launched()
        await rig.coordinator.requestNeeded(.screenRecording)

        await Self.tick(rig)
        await Self.tick(rig)

        #expect(rig.sleeper.recorded.count == 3)
    }

    // Both opens find the window closed before their probe; only one
    // starts a poll after it.
    @Test("two opens that race through the probe start one poll")
    func racingOpensStartOnePoll() async {
        let gate = Gate(.held)
        let rig = Rig(screenRecording: .denied, probeGate: gate)
        let coordinator = rig.coordinator
        let launch = Task { await coordinator.launched() }
        await gate.waitForArrivals(1)
        let request = Task { await coordinator.requestNeeded(.screenRecording) }
        await gate.waitForArrivals(2)
        gate.release()
        await launch.value
        await request.value

        await Self.tick(rig)
        await Self.tick(rig)

        #expect(rig.sleeper.recorded.count == 3)
    }

    @Test("Done stops polling")
    func pollingStopsOnDone() async {
        let rig = Rig(screenRecording: .denied, sleeper: FakePollSleeper(.never))
        await rig.coordinator.launched()

        rig.window.send(.chose(.done))
        await rig.sleeper.waitForCancellations(1)

        #expect(rig.sleeper.recorded.count == 1)
    }

    @Test("the person closing the window stops polling")
    func pollingStopsOnClose() async {
        let rig = Rig(screenRecording: .denied, sleeper: FakePollSleeper(.never))
        await rig.coordinator.launched()

        rig.window.send(.closed)
        await rig.sleeper.waitForCancellations(1)

        #expect(rig.sleeper.recorded.count == 1)
    }

    // The window ignores events once Sashwire quits to reopen, so it
    // never sees `.closed`.
    @Test("Reopen stops polling while Sashwire quits")
    func pollingStopsOnReopen() async {
        let rig = Rig(screenRecording: .denied, sleeper: FakePollSleeper(.never))
        await rig.coordinator.launched()

        rig.window.send(.chose(.reopen))
        await rig.sleeper.waitForCancellations(1)

        #expect(rig.relauncher.quitCount == 1)
    }

    @Test("a window opened again after it closed polls again")
    func pollsAgainAfterReopening() async {
        let rig = Rig(screenRecording: .denied, sleeper: FakePollSleeper(.never))
        await rig.coordinator.launched()
        rig.window.send(.closed)
        await rig.coordinator.openFromMenu()

        rig.window.send(.chose(.done))
        await rig.sleeper.waitForCancellations(2)

        #expect(rig.sleeper.recorded.count == 2)
    }

    @Test("polling stops when the coordinator goes away")
    func pollingStopsWhenReleased() async {
        let sleeper = FakePollSleeper(.never)
        do {
            let rig = Rig(screenRecording: .denied, sleeper: sleeper)
            await rig.coordinator.launched()
        }

        await sleeper.waitForCancellations(1)

        #expect(sleeper.recorded.count == 1)
    }

    // Skip keeps the launch from probing; the menu forgets it, so the
    // first poll probes, and that probe waits until the gate opens. The
    // cancelled poll then sleeps once more, which ends it at once:
    // `waitForPark()` returns at that sleep.
    @Test("a window closed during a poll's probe stays closed")
    func closedDuringProbeStaysClosed() async {
        let gate = Gate(.held, onCancel: .keepsWaiting)
        let record = SetupRecord(deferred: [.remoteLogin], progress: .idle, awaiting: [])
        let rig = Rig(screenRecording: .denied, record: record, probeGate: gate)
        await rig.coordinator.launched()
        await rig.coordinator.openFromMenu()
        rig.sleeper.advance()
        await gate.waitForArrivals(1)

        rig.window.send(.closed)
        gate.release()
        await rig.sleeper.waitForPark()

        #expect(rig.window.presented.count == 2)
        #expect(rig.memory.saved.last?.progress == .idle)
    }
}
