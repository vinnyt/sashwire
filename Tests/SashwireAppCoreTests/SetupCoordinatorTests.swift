import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

// When the setup window opens, and how. Its buttons are in
// SetupCoordinatorTests+Actions.swift.
//
// The rig grants everything by default, so the window stays closed at
// launch: a test that opens it at launch denies Screen Recording, and one
// that needs it open with everything granted opens it from the menu.
@MainActor
@Suite("Setup coordinator", .timeLimit(.minutes(1)))
struct SetupCoordinatorTests {
    typealias Rig = SetupRig

    // Both steps put off with "Not now" and "Skip".
    static let bothPutOff = SetupRecord(
        deferred: [.accessibility, .remoteLogin], progress: .idle, awaiting: [])

    // MARK: - Launch

    @Test("a launch without Screen Recording opens the window in front, without focus")
    func launchOpensInFront() async {
        let rig = Rig(screenRecording: .denied)

        await rig.coordinator.launched()

        #expect(rig.focuses == [.front])
        #expect(rig.presentedStep == .screenRecording)
        #expect(rig.memory.saved.last?.progress == .inProgress)
    }

    @Test("a launch with everything granted leaves the window closed and asks nothing")
    func launchStaysClosedWhenGranted() async {
        let rig = Rig()

        await rig.coordinator.launched()

        #expect(rig.window.presented == [])
        #expect(rig.system.calls == [])
    }

    // After a reopen, or a quit mid-setup by another route.
    @Test("a launch reopens unfinished setup at the next missing step")
    func launchResumesUnfinishedSetup() async {
        let rig = Rig(record: SetupRecord(deferred: [], progress: .inProgress, awaiting: []))

        await rig.coordinator.launched()

        #expect(rig.focuses == [.front])
        #expect(rig.presentedStep == .remoteLogin)
    }

    @Test(
        "a launch opens for a missing Accessibility only with input, and not after Not now",
        arguments: [
            (InputSupport.unavailable, Set<DeferrableStep>(), [SetupFocus]()),
            (InputSupport.available, Set<DeferrableStep>(), [SetupFocus.front]),
            (InputSupport.available, Set([DeferrableStep.accessibility]), [SetupFocus]()),
        ]
    )
    func launchAccessibility(
        input: InputSupport, deferred: Set<DeferrableStep>, expected: [SetupFocus]
    ) async {
        let record = SetupRecord(deferred: deferred, progress: .idle, awaiting: [])
        let rig = Rig(accessibility: .denied, input: input, record: record)

        await rig.coordinator.launched()

        #expect(rig.focuses == expected)
    }

    @Test("the first page already shows what the Remote Login probe found")
    func firstPageWaitsForProbe() async {
        let rig = Rig(screenRecording: .denied, probes: [.accepted])

        await rig.coordinator.launched()

        let rows = rig.window.presented.first?.page.rows ?? []
        #expect(rows.first { $0.step == .remoteLogin }?.mark == .done)
    }

    @Test("an open that finds the window opened during its probe only brings it to the front")
    func openDuringProbeOnlyPresents() async {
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

        #expect(rig.focuses == [.front, .front])
        #expect(rig.memory.saved.count == 1)
    }

    @Test("the first page shows a reading taken during the probe")
    func firstPageUsesLatestReading() async {
        let gate = Gate(.held)
        let rig = Rig(screenRecording: .denied, probeGate: gate)
        let coordinator = rig.coordinator

        let launch = Task { await coordinator.launched() }
        await gate.waitForArrivals(1)
        rig.permissions.set(.screenRecording, .granted)
        await coordinator.menuOpened()
        gate.release()
        await launch.value

        #expect(rig.focuses == [.front])
        #expect(rig.presentedStep == .reopen)
    }

    // MARK: - Menu and requests

    @Test("the menu opens the window focused and forgets Not now and Skip")
    func menuOpensFocusedAndClearsChoices() async {
        let rig = Rig(record: Self.bothPutOff)

        await rig.coordinator.openFromMenu()

        #expect(rig.focuses == [.focused])
        #expect(rig.memory.saved.last?.deferred == [])
    }

    @Test("a request refused for Screen Recording brings the window to the front, without focus")
    func requestOpensInFront() async {
        let rig = Rig(screenRecording: .denied)

        await rig.coordinator.requestNeeded(.screenRecording)

        #expect(rig.focuses == [.front])
    }

    @Test("a request that needs Accessibility forgets Not now, but not Skip")
    func requestForAccessibilityClearsNotNow() async {
        let rig = Rig(accessibility: .denied, input: .available, record: Self.bothPutOff)

        await rig.coordinator.requestNeeded(.accessibility)

        #expect(rig.memory.saved.last?.deferred == [.remoteLogin])
    }

    @Test("without input, a request for Accessibility opens nothing and forgets nothing")
    func accessibilityRequestIgnoredWithoutInput() async {
        let rig = Rig(accessibility: .denied, record: Self.bothPutOff)

        await rig.coordinator.requestNeeded(.accessibility)

        #expect(rig.window.presented == [])
        #expect(rig.memory.saved == [])
    }

    // A CLI that retries while the window is open.
    @Test("a request while the window is open brings it to the front again, and does no more")
    func requestWhileOpenBringsToFront() async {
        let rig = Rig(screenRecording: .denied)
        await rig.coordinator.launched()
        let saves = rig.memory.saved.count

        await rig.coordinator.requestNeeded(.screenRecording)

        #expect(rig.focuses == [.front, .front])
        #expect(rig.system.calls == [.probe])
        #expect(rig.memory.saved.count == saves)
    }

    @Test("an open that moves the window to another step closes the old step's drag helper")
    func secondOpenClosesOldHelper() async {
        let rig = Rig(screenRecording: .denied)
        await rig.coordinator.launched()
        rig.window.send(.chose(.openSettings(.screenRecording)))
        rig.permissions.set(.screenRecording, .granted)

        await rig.coordinator.requestNeeded(.screenRecording)

        #expect(rig.presentedStep == .reopen)
        #expect(rig.helper.closeCount == 1)
    }

    // macOS may report the grant only after a reopen.
    @Test("a request refused for Screen Recording that reads granted asks for a reopen")
    func refusedRequestMeansReopen() async {
        let rig = Rig()

        await rig.coordinator.requestNeeded(.screenRecording)

        #expect(rig.presentedStep == .reopen)
    }

    @Test("the window opens again, from the start, after the person closed it")
    func opensAgainAfterClose() async {
        let rig = Rig(screenRecording: .denied)
        await rig.coordinator.launched()
        rig.window.send(.closed)

        await rig.coordinator.openFromMenu()

        #expect(rig.focuses == [.front, .focused])
        #expect(rig.system.calls == [.probe, .probe])
        #expect(rig.memory.saved.last?.progress == .inProgress)
    }

    // MARK: - Revocation

    @Test("opening the menu after Screen Recording was revoked brings the window to the front")
    func menuOpenedRaisesOnRevoke() async {
        let rig = Rig()
        await rig.coordinator.launched()
        rig.permissions.set(.screenRecording, .denied)

        await rig.coordinator.menuOpened()

        #expect(rig.focuses == [.front])
        #expect(rig.presentedStep == .screenRecording)
    }

    @Test("opening the menu while a permission stays missing doesn't open the window again")
    func menuOpenedDoesNotNag() async {
        let rig = Rig(screenRecording: .denied)
        await rig.coordinator.launched()
        rig.window.send(.closed)

        await rig.coordinator.menuOpened()

        #expect(rig.window.presented.count == 1)
    }

    @Test("the first reading, on opening the menu, finds nothing revoked")
    func firstReadFindsNoRevoke() async {
        let rig = Rig(screenRecording: .denied)

        await rig.coordinator.menuOpened()

        #expect(rig.window.presented == [])
    }

    @Test("a revoked Accessibility brings the window to the front once Sashwire has input")
    func accessibilityRevokeRaises() async {
        let rig = Rig(input: .available)
        await rig.coordinator.launched()
        rig.permissions.set(.accessibility, .denied)

        await rig.coordinator.menuOpened()

        #expect(rig.focuses == [.front])
        #expect(rig.presentedStep == .accessibility)
    }

    @Test("a revoked Accessibility the person put off doesn't open the window")
    func declinedAccessibilityRevokeIgnored() async {
        let record = SetupRecord(deferred: [.accessibility], progress: .idle, awaiting: [])
        let rig = Rig(input: .available, record: record)
        await rig.coordinator.launched()
        rig.permissions.set(.accessibility, .denied)

        await rig.coordinator.menuOpened()

        #expect(rig.window.presented == [])
    }

    @Test("without input, a revoked Accessibility doesn't open the window")
    func accessibilityRevokeIgnoredWithoutInput() async {
        let rig = Rig()
        await rig.coordinator.launched()
        rig.permissions.set(.accessibility, .denied)

        await rig.coordinator.menuOpened()

        #expect(rig.window.presented == [])
    }
}
