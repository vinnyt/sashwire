import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

extension SetupCoordinatorTests {
    // The trip to System Settings: asking macOS from 27.3, and keeping the
    // setup window clear of macOS's windows.
    //
    // The setup window is at (480, 300, 480, 300) in AppKit space, on a
    // 900-point screen.
    @MainActor
    @Suite("Setup coordinator: System Settings", .timeLimit(.minutes(1)))
    struct Settings {
        // Over the setup window, in window-list space (y down).
        private static let alert = Rig.Fixtures.rect(490, 312, 461, 181)
        private static let settings = Rig.Fixtures.rect(200, 75, 715, 600)

        // Where the setup window clears each, in AppKit space.
        private static let belowAlert = Point(x: 480, y: 95)
        private static let rightOfSettings = Point(x: 927, y: 300)

        // Right of System Settings, top-aligned, in AppKit space.
        private static let helperBesideSettings = Point(x: 927, y: 665)

        // Lets the poll's sleep end, then waits until it sleeps again.
        private static func tick(_ rig: Rig) async {
            rig.sleeper.advance()
            await rig.sleeper.waitForPark()
        }

        // A rig on the Screen Recording step whose Open System Settings was
        // pressed.
        private static func pressed(
            control: ControlPermission = .protectionOverride
        ) async -> Rig {
            let rig = Rig(screenRecording: .denied, control: control)
            await rig.coordinator.launched()
            rig.window.send(.chose(.openSettings(.screenRecording)))
            return rig
        }

        // What setup asked of macOS, without the Remote Login probes.
        private static func calls(_ rig: Rig) -> [SetupSystemCall] {
            rig.system.calls.filter { $0 != .probe }
        }

        // MARK: - Asking

        // macOS lists only the apps that asked, and takes no drag there.
        @Test("from macOS 27.3, Open System Settings asks for Screen Recording")
        func asksForScreenRecording() async {
            let rig = await Self.pressed()

            #expect(Self.calls(rig) == [.askForScreenRecording])
            #expect(rig.helper.shown == [])
            #expect(
                rig.window.updates.last?.panel.detail == "Turned it on? Reopen Sashwire to use it.")
        }

        // macOS shows its alert only the first time, and takes a moment to.
        @Test("when three polls see no alert, setup opens the page and the helper, once")
        func opensPageWithoutAlert() async {
            let rig = await Self.pressed()
            await Self.tick(rig)
            await Self.tick(rig)
            #expect(Self.calls(rig) == [.askForScreenRecording])

            await Self.tick(rig)
            await Self.tick(rig)

            #expect(Self.calls(rig) == [.askForScreenRecording, .open(.screenRecording)])
            #expect(rig.helper.shown.count == 1)
            #expect(
                rig.helper.texts
                    == [HelperText(for: .screenRecording, control: .protectionOverride)])
        }

        // The alert has its own Open System Settings button.
        @Test("while macOS's alert shows, setup leaves opening the page to it")
        func alertOpensPage() async {
            let rig = await Self.pressed()
            await Self.tick(rig)
            rig.finder.setAlerts([Self.alert])
            await Self.tick(rig)
            await Self.tick(rig)
            #expect(rig.helper.shown == [])

            rig.finder.setAlerts([])
            rig.finder.set(.open([Self.settings]))
            await Self.tick(rig)

            #expect(Self.calls(rig) == [.askForScreenRecording])
            #expect(rig.helper.shown == [Self.helperBesideSettings])
        }

        @Test("after Deny in the alert nothing opens, and the button asks again")
        func denied() async {
            let rig = await Self.pressed()
            rig.finder.setAlerts([Self.alert])
            await Self.tick(rig)
            rig.finder.setAlerts([])
            await Self.tick(rig)
            await Self.tick(rig)
            #expect(rig.helper.shown == [])

            rig.window.send(.chose(.openSettings(.screenRecording)))

            #expect(Self.calls(rig) == [.askForScreenRecording, .askForScreenRecording])
        }

        @Test("a grant before the page opens ends the trip")
        func grantEndsTrip() async {
            let rig = await Self.pressed()
            rig.permissions.set(.screenRecording, .granted)

            await Self.tick(rig)

            #expect(Self.calls(rig) == [.askForScreenRecording])
            #expect(rig.helper.shown == [])
        }

        // Without Apple's assistive technology entitlement, asking shows no
        // alert; reading the permission already lists Sashwire under +.
        @Test("from macOS 27.3, control of apps only opens its page")
        func controlOnlyOpens() async {
            let rig = Rig(
                accessibility: .denied, input: .available, control: .protectionOverride)
            await rig.coordinator.launched()

            rig.window.send(.chose(.openSettings(.accessibility)))

            #expect(Self.calls(rig) == [.open(.accessibility)])
        }

        // MARK: - Out of the way

        @Test("the setup window moves clear of macOS's alert")
        func clearsAlert() async {
            let rig = await Self.pressed()
            rig.finder.setAlerts([Self.alert])

            await Self.tick(rig)

            #expect(rig.window.moves == [Self.belowAlert])
        }

        @Test(
            "the setup window moves clear of System Settings",
            arguments: [ControlPermission.accessibility, .deviceControl, .protectionOverride])
        func clearsSettings(control: ControlPermission) async {
            let rig = await Self.pressed(control: control)
            rig.finder.set(.open([Self.settings]))

            await Self.tick(rig)
            await Self.tick(rig)

            #expect(rig.window.moves == [Self.rightOfSettings])
        }

        @Test("the setup window moves clear of Sharing's page too")
        func clearsSharing() async {
            let rig = Rig()
            await rig.coordinator.openFromMenu()
            rig.window.send(.chose(.openSettings(.sharing)))
            rig.finder.set(.open([Self.settings]))

            await Self.tick(rig)

            #expect(rig.window.moves == [Self.rightOfSettings])
        }

        @Test("the setup window stays where the person then puts it")
        func staysWherePut() async {
            let rig = await Self.pressed(control: .accessibility)
            rig.finder.set(.open([Self.settings]))
            await Self.tick(rig)

            rig.window.frame = Rig.windowFrame
            await Self.tick(rig)

            #expect(rig.window.moves == [Self.rightOfSettings])
        }

        @Test("System Settings opened some other way doesn't move the setup window")
        func othersDontMoveIt() async {
            let rig = Rig(screenRecording: .denied)
            await rig.coordinator.launched()
            rig.finder.set(.open([Self.settings]))

            await Self.tick(rig)

            #expect(rig.window.moves == [])
        }
    }
}
