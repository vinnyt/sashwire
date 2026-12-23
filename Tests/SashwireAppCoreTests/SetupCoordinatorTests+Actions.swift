import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

extension SetupCoordinatorTests {
    // How a test opens the window before pressing a button.
    enum Opening: CaseIterable, Sendable {
        case launch
        case menu
        case request

        @MainActor
        func open(_ coordinator: SetupCoordinator) async {
            switch self {
            case .launch:
                await coordinator.launched()
            case .menu:
                await coordinator.openFromMenu()
            case .request:
                await coordinator.requestNeeded(.screenRecording)
            }
        }
    }

    // The setup window's buttons, closing it, and Reopen.
    @MainActor
    @Suite("Setup coordinator: buttons", .timeLimit(.minutes(1)))
    struct Actions {
        // Right of the setup window, top-aligned, in AppKit space.
        static let besideWindow = Point(x: 972, y: 440)

        // A rig whose window opened at launch on the Screen Recording step.
        private static func openOnScreenRecording(
            bundlePath: String = Rig.Fixtures.host.bundlePath,
            relaunch: FakeRelauncher.Mode = .succeeds
        ) async -> Rig {
            let rig = Rig(screenRecording: .denied, bundlePath: bundlePath, relaunch: relaunch)
            await rig.coordinator.launched()
            return rig
        }

        // A rig whose window opened at launch on the Accessibility step.
        private static func openOnAccessibility(
            control: ControlPermission = .accessibility
        ) async -> Rig {
            let rig = Rig(accessibility: .denied, input: .available, control: control)
            await rig.coordinator.launched()
            return rig
        }

        // MARK: - Open System Settings

        // Its page takes the helper's icon, so nothing needs macOS's alert.
        @Test("before macOS 27.3, Open System Settings opens the page and doesn't ask macOS")
        func openSettingsOnlyOpens() async {
            let rig = await Self.openOnScreenRecording()

            rig.window.send(.chose(.openSettings(.screenRecording)))

            #expect(rig.system.calls == [.probe, .open(.screenRecording)])
        }

        @Test("with input, Open System Settings opens Accessibility's page and the drag helper")
        func openAccessibilitySettings() async {
            let rig = await Self.openOnAccessibility()

            rig.window.send(.chose(.openSettings(.accessibility)))

            #expect(rig.system.calls == [.probe, .open(.accessibility)])
            #expect(rig.helper.shown == [Self.besideWindow])
        }

        @Test(
            "the drag helper explains the page as this Mac's macOS has it",
            arguments: [
                ControlPermission.accessibility, .deviceControl, .protectionOverride,
            ]
        )
        func helperExplainsPage(control: ControlPermission) async {
            let rig = await Self.openOnAccessibility(control: control)

            rig.window.send(.chose(.openSettings(.accessibility)))

            #expect(rig.helper.texts == [HelperText(for: .accessibility, control: control)])
        }

        @Test("once System Settings was opened for Screen Recording, the step offers a reopen")
        func openSettingsOffersReopen() async {
            let rig = await Self.openOnScreenRecording()

            rig.window.send(.chose(.openSettings(.screenRecording)))

            #expect(
                rig.window.updates.last?.panel.detail == "Turned it on? Reopen Sashwire to use it.")
            #expect(rig.window.presented.count == 1)
        }

        @Test("Open System Settings shows the drag helper beside the setup window")
        func openSettingsShowsHelper() async {
            let rig = await Self.openOnScreenRecording()

            rig.window.send(.chose(.openSettings(.screenRecording)))

            #expect(rig.helper.shown == [Self.besideWindow])
        }

        @Test("Open Sharing Settings only opens the page: nothing to ask for, no helper")
        func sharingPaneNeitherAsksNorHelps() async {
            let rig = Rig()
            await rig.coordinator.openFromMenu()

            rig.window.send(.chose(.openSettings(.sharing)))

            #expect(rig.system.calls == [.probe, .open(.sharing)])
            #expect(rig.helper.shown == [])
        }

        @Test(
            "without input, Accessibility is never asked for or opened",
            arguments: Opening.allCases
        )
        func neverAsksForAccessibilityWithoutInput(opening: Opening) async {
            let rig = Rig(screenRecording: .denied, accessibility: .denied)
            await opening.open(rig.coordinator)

            rig.window.send(.chose(.openSettings(.accessibility)))

            #expect(!rig.system.calls.contains(.open(.accessibility)))
            #expect(rig.helper.shown == [])
            #expect(rig.memory.saved.allSatisfy { $0.awaiting.isEmpty })
        }

        // MARK: - Not now, Skip and Done

        @Test("Not now puts Accessibility off and brings the next step to the front")
        func notNowRemembered() async {
            let rig = await Self.openOnAccessibility()

            rig.window.send(.chose(.notNow))

            #expect(rig.memory.saved.last?.deferred == [.accessibility])
            #expect(rig.presentedStep == .remoteLogin)
            #expect(rig.focuses.last == .front)
        }

        @Test("Not now closes the drag helper")
        func notNowClosesHelper() async {
            let rig = await Self.openOnAccessibility()
            rig.window.send(.chose(.openSettings(.accessibility)))

            rig.window.send(.chose(.notNow))

            #expect(rig.helper.closeCount == 1)
        }

        @Test("Skip puts Remote Login off and moves on to Ready")
        func skipRemembered() async {
            let rig = Rig()
            await rig.coordinator.openFromMenu()

            rig.window.send(.chose(.skip))

            #expect(rig.memory.saved.last?.deferred == [.remoteLogin])
            #expect(rig.presentedStep == .done)
        }

        @Test("Done closes the window and ends setup")
        func doneClosesAndForgets() async {
            let rig = Rig(probes: [.accepted])
            await rig.coordinator.openFromMenu()

            rig.window.send(.chose(.done))

            #expect(rig.window.closeCount == 1)
            #expect(rig.memory.saved.last?.progress == .idle)
        }

        // MARK: - Closing

        @Test("the person closing the window ends setup, without closing it again")
        func closedByPersonForgets() async {
            let rig = await Self.openOnScreenRecording()

            rig.window.send(.closed)

            #expect(rig.window.closeCount == 0)
            #expect(rig.memory.saved.last?.progress == .idle)
        }

        @Test("closing the window closes the drag helper")
        func closingHidesHelper() async {
            let rig = await Self.openOnScreenRecording()
            rig.window.send(.chose(.openSettings(.screenRecording)))

            rig.window.send(.closed)

            #expect(rig.helper.closeCount == 1)
        }

        @Test("a choice that comes after the window closed does nothing")
        func closedWindowIgnoresChoices() async {
            let rig = await Self.openOnScreenRecording()
            rig.window.send(.closed)
            let saves = rig.memory.saved.count

            rig.window.send(.chose(.skip))
            rig.window.send(.chose(.openSettings(.screenRecording)))

            #expect(rig.window.presented.count == 1)
            #expect(rig.memory.saved.count == saves)
            #expect(rig.system.calls == [.probe])
        }

        // MARK: - Reopen

        @Test("Reopen starts the relaunch, then quits, leaving setup unfinished")
        func reopenSpawnsThenQuits() async throws {
            let rig = await Self.openOnScreenRecording()

            rig.window.send(.chose(.reopen))

            let command = try #require(
                RelaunchPlan.command(
                    processID: 4321, bundlePath: "/Users/v/Applications/Sashwire.app"))
            #expect(rig.relauncher.spawned == [command])
            #expect(rig.relauncher.quitCount == 1)
            #expect(rig.memory.saved.last?.progress == .inProgress)
        }

        // Quitting closes the window, which must not end setup.
        @Test("the window closing while Sashwire quits to reopen keeps setup unfinished")
        func reopenThenCloseKeepsProgress() async {
            let rig = await Self.openOnScreenRecording()
            rig.window.send(.chose(.reopen))
            let saves = rig.memory.saved.count

            rig.window.send(.closed)

            #expect(rig.memory.saved.last?.progress == .inProgress)
            #expect(rig.memory.saved.count == saves)
        }

        // AppKit can close the window inside quit(), while Sashwire
        // terminates: Sashwire is already marked as quitting by then.
        @Test("the window closing inside quit keeps setup unfinished")
        func closedInsideQuitKeepsProgress() async {
            let rig = await Self.openOnScreenRecording()
            let window = rig.window
            rig.relauncher.onQuit = { window.send(.closed) }
            let saves = rig.memory.saved.count

            rig.window.send(.chose(.reopen))

            #expect(rig.relauncher.quitCount == 1)
            #expect(rig.memory.saved.last?.progress == .inProgress)
            #expect(rig.memory.saved.count == saves)
        }

        @Test("when the relaunch can't start, Sashwire keeps running and setup goes on")
        func reopenFailureKeepsRunning() async {
            let rig = await Self.openOnScreenRecording(relaunch: .fails)

            rig.window.send(.chose(.reopen))
            rig.window.send(.closed)

            #expect(rig.relauncher.spawned.count == 1)
            #expect(rig.relauncher.quitCount == 0)
            #expect(rig.memory.saved.last?.progress == .idle)
        }

        @Test("outside an app bundle, Reopen does nothing")
        func reopenOutsideBundleDoesNothing() async {
            let rig = await Self.openOnScreenRecording(bundlePath: "/Users/v/dev/.build/debug")

            rig.window.send(.chose(.reopen))

            #expect(rig.relauncher.spawned == [])
            #expect(rig.relauncher.quitCount == 0)
        }
    }
}
