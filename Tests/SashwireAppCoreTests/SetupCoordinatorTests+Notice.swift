import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

extension SetupCoordinatorTests {
    // Once a permission the person was sent to System Settings to grant
    // is on, the window says so. Screen Recording counts once it is in
    // effect, after a reopen; Accessibility live, once Sashwire has input.
    @MainActor
    @Suite("Setup coordinator: grant notice", .timeLimit(.minutes(1)))
    struct Notice {
        static let screenRecordingOn = SetupText.notice(
            for: [.screenRecording], control: .accessibility, reach: .everyApp)
        static let accessibilityOn = SetupText.notice(
            for: [.accessibility], control: .accessibility, reach: .everyApp)

        // A record that awaits `awaiting`, with nothing put off unless the
        // test says so and no setup under way.
        private static func awaiting(
            _ awaiting: Set<PermissionKind>, deferred: Set<DeferrableStep> = []
        ) -> SetupRecord {
            SetupRecord(deferred: deferred, progress: .idle, awaiting: awaiting)
        }

        // Lets the poll's sleep end, then waits until it sleeps again.
        private static func tick(_ rig: Rig) async {
            rig.sleeper.advance()
            await rig.sleeper.waitForPark()
        }

        // Launches, then lets the window move on from the step it came back
        // to: the notice shows on the page after it.
        private static func launchAndMoveOn(_ rig: Rig) async {
            await rig.coordinator.launched()
            await tick(rig)
        }

        // MARK: - Awaiting a grant

        @Test(
            "Open System Settings remembers the permission the person was sent to grant",
            arguments: [SettingsPane.screenRecording, .accessibility]
        )
        func openSettingsAwaitsGrant(pane: SettingsPane) async throws {
            let kind = try #require(pane.permission)
            let rig = Rig(screenRecording: .denied, accessibility: .denied, input: .available)
            await rig.coordinator.launched()

            rig.window.send(.chose(.openSettings(pane)))

            #expect(rig.memory.saved.last?.awaiting == [kind])
        }

        @Test("Open Sharing Settings awaits no grant")
        func sharingAwaitsNothing() async {
            let rig = Rig()
            await rig.coordinator.openFromMenu()

            rig.window.send(.chose(.openSettings(.sharing)))

            #expect(rig.memory.saved.allSatisfy { $0.awaiting.isEmpty })
        }

        // A later launch announces it, after macOS's own Quit & Reopen.
        @Test("closing the window keeps the awaited grant")
        func closingKeepsAwaiting() async {
            let rig = Rig(screenRecording: .denied)
            await rig.coordinator.launched()
            rig.window.send(.chose(.openSettings(.screenRecording)))

            rig.window.send(.closed)

            #expect(rig.memory.saved.last == Self.awaiting([.screenRecording]))
        }

        // MARK: - At launch

        @Test("a launch announces an awaited Screen Recording grant in front, without focus")
        func launchAnnouncesGrant() async {
            let rig = Rig(record: Self.awaiting([.screenRecording]), probes: [.accepted])

            await Self.launchAndMoveOn(rig)

            #expect(rig.focuses == [.front, .front])
            #expect(rig.window.presented.last?.page.notice == Self.screenRecordingOn)
            #expect(rig.presentedStep == .done)
            #expect(rig.memory.saved.last?.awaiting == [])
        }

        @Test("the notice shows above the next missing step")
        func launchNoticeAboveNextStep() async {
            let rig = Rig(record: Self.awaiting([.screenRecording]))

            await Self.launchAndMoveOn(rig)

            #expect(rig.window.presented.last?.page.notice == Self.screenRecordingOn)
            #expect(rig.presentedStep == .remoteLogin)
        }

        @Test("an awaited permission still off at launch isn't announced, and stays awaited")
        func launchKeepsAwaitingMissing() async {
            let rig = Rig(screenRecording: .denied, record: Self.awaiting([.screenRecording]))

            await rig.coordinator.launched()

            #expect(rig.window.presented.last?.page.notice == [])
            #expect(rig.memory.saved.last?.awaiting == [.screenRecording])
        }

        @Test("two grants that take effect at once are announced together")
        func launchAnnouncesBoth() async {
            let record = Self.awaiting([.screenRecording, .accessibility])
            let rig = Rig(input: .available, record: record)

            await Self.launchAndMoveOn(rig)

            let both = SetupText.notice(
                for: [.screenRecording, .accessibility], control: .accessibility, reach: .everyApp)
            #expect(rig.window.presented.last?.page.notice == both)
        }

        // Without input nothing types or clicks, so the notice would be
        // wrong.
        @Test("without input, an awaited Accessibility is neither announced nor forgotten")
        func accessibilityNeedsInput() async {
            let rig = Rig(record: Self.awaiting([.accessibility]))

            await rig.coordinator.launched()

            #expect(rig.window.presented == [])
            #expect(rig.memory.saved == [])
        }

        // MARK: - While the window is open

        @Test("an Accessibility grant is announced on the next poll, above the next step")
        func accessibilityAnnouncedLive() async {
            let rig = Rig(accessibility: .denied, input: .available)
            await rig.coordinator.launched()
            rig.window.send(.chose(.openSettings(.accessibility)))
            rig.permissions.set(.accessibility, .granted)

            await Self.tick(rig)

            #expect(rig.presentedStep == .remoteLogin)
            #expect(rig.window.presented.last?.page.notice == Self.accessibilityOn)
            #expect(rig.memory.saved.last?.awaiting == [])
        }

        // A poll announces only after its probe: a window closed during
        // the probe cancels the poll, and the grant stays awaited for the
        // next menu open. Skip keeps the launch from probing; the menu
        // forgets it, so the first poll probes and waits at the gate.
        @Test("a window closed during a poll's probe keeps the grant to announce later")
        func closedDuringProbeKeepsGrant() async {
            let gate = Gate(.held, onCancel: .keepsWaiting)
            let record = SetupRecord(
                deferred: [.remoteLogin], progress: .idle, awaiting: [.accessibility])
            let rig = Rig(
                accessibility: .denied, input: .available, record: record, probeGate: gate)
            await rig.coordinator.launched()
            await rig.coordinator.openFromMenu()
            rig.permissions.set(.accessibility, .granted)
            rig.sleeper.advance()
            await gate.waitForArrivals(1)

            rig.window.send(.closed)
            gate.release()
            await rig.sleeper.waitForPark()

            #expect(rig.window.presented.count == 2)
            #expect(rig.memory.saved.last?.awaiting == [.accessibility])
            await rig.coordinator.menuOpened()
            #expect(rig.window.presented.last?.page.notice == Self.accessibilityOn)
        }

        // Sashwire can't show windows until it reopens.
        @Test("a Screen Recording grant waiting for a reopen isn't announced yet")
        func reopenNotAnnounced() async {
            let rig = Rig(screenRecording: .denied)
            await rig.coordinator.launched()
            rig.window.send(.chose(.openSettings(.screenRecording)))
            rig.permissions.set(.screenRecording, .granted)

            await Self.tick(rig)

            #expect(rig.presentedStep == .reopen)
            #expect(rig.window.presented.last?.page.notice == [])
            #expect(rig.memory.saved.last?.awaiting == [.screenRecording])
        }

        @Test("the notice stays while the step stays")
        func noticeStaysWithStep() async {
            let rig = Rig(record: Self.awaiting([.screenRecording]))
            await Self.launchAndMoveOn(rig)

            await Self.tick(rig)

            #expect(rig.window.presented.count == 2)
            #expect(rig.window.updates == [])
        }

        @Test("the notice goes once another step is current")
        func noticeGoesWithStep() async {
            let rig = Rig(
                record: Self.awaiting([.screenRecording]),
                probes: [.notAccepted, .notAccepted, .accepted])
            await Self.launchAndMoveOn(rig)

            await Self.tick(rig)

            #expect(rig.presentedStep == .done)
            #expect(rig.window.presented.last?.page.notice == [])
        }

        @Test("the notice goes at the next button press")
        func noticeGoesOnPress() async {
            let rig = Rig(record: Self.awaiting([.screenRecording]))
            await Self.launchAndMoveOn(rig)

            rig.window.send(.chose(.openSettings(.sharing)))

            #expect(rig.presentedStep == .remoteLogin)
            #expect(rig.window.updates.last?.notice == [])
            #expect(rig.window.updates.count == 1)
        }

        @Test("a window opened again after it closed shows no old notice")
        func noticeGoesOnClose() async {
            let rig = Rig(record: Self.awaiting([.screenRecording]))
            await Self.launchAndMoveOn(rig)
            rig.window.send(.closed)

            await rig.coordinator.openFromMenu()

            #expect(rig.window.presented.last?.page.notice == [])
        }

        // MARK: - Opening the menu

        @Test("opening the menu after an awaited Accessibility came on announces it in front")
        func menuOpenedAnnouncesGrant() async {
            let record = Self.awaiting([.accessibility], deferred: [.accessibility])
            let rig = Rig(accessibility: .denied, input: .available, record: record)
            await rig.coordinator.launched()
            rig.permissions.set(.accessibility, .granted)

            await rig.coordinator.menuOpened()

            #expect(rig.focuses == [.front])
            #expect(rig.window.presented.last?.page.notice == Self.accessibilityOn)
            #expect(rig.memory.saved.last?.awaiting == [])
        }

        @Test("opening the menu announces a grant only once")
        func menuOpenedAnnouncesOnce() async {
            let rig = Rig(record: Self.awaiting([.screenRecording]))
            await rig.coordinator.launched()
            rig.window.send(.closed)

            await rig.coordinator.menuOpened()

            #expect(rig.window.presented.count == 1)
        }

        // MARK: - Celebrating

        // The burst plays where a notice first appears; showing the same
        // notice again doesn't replay it.
        @Test("a notice celebrates as it first shows, not when the window shows it again")
        func celebratesOnce() async {
            let rig = Rig(record: Self.awaiting([.screenRecording]))
            await Self.launchAndMoveOn(rig)

            await Self.tick(rig)
            await rig.coordinator.openFromMenu()

            #expect(rig.window.presented.map(\.page.celebrates) == [false, true, false])
            #expect(rig.window.presented.last?.page.notice == Self.screenRecordingOn)
            #expect(rig.window.updates == [])
        }

        @Test("a later grant celebrates again; a page without a notice doesn't")
        func laterGrantCelebrates() async {
            let rig = Rig(
                accessibility: .denied, input: .available,
                record: Self.awaiting([.screenRecording]))
            await Self.launchAndMoveOn(rig)
            rig.window.send(.chose(.openSettings(.accessibility)))
            rig.permissions.set(.accessibility, .granted)

            await Self.tick(rig)

            #expect(rig.window.presented.map(\.page.celebrates) == [false, true, true])
            #expect(rig.window.presented.last?.page.notice == Self.accessibilityOn)
            #expect(rig.window.updates.map(\.celebrates) == [false])
        }

        // Accessibility put off with "Not now" has no row, so its grant is
        // announced above the same step, in place.
        @Test("a grant announced above the same step celebrates in place, once")
        func celebratesInPlace() async {
            let record = SetupRecord(
                deferred: [.accessibility], progress: .inProgress, awaiting: [.accessibility])
            let rig = Rig(accessibility: .denied, input: .available, record: record)
            await rig.coordinator.launched()
            rig.permissions.set(.accessibility, .granted)

            await Self.tick(rig)
            await Self.tick(rig)

            #expect(rig.window.presented.map(\.page.celebrates) == [false])
            #expect(rig.window.updates.map(\.celebrates) == [true])
            #expect(rig.window.updates.last?.notice == Self.accessibilityOn)
        }
    }
}
