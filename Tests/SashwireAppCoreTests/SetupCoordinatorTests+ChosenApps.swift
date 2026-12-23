import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

extension SetupCoordinatorTests {
    // The person lets Sashwire control only some apps, on macOS 27.3 or
    // later, and settles for that or goes on to full access.
    @MainActor
    @Suite("Setup coordinator: chosen apps", .timeLimit(.minutes(1)))
    struct ChosenApps {
        // A rig on the control step whose Open System Settings was pressed,
        // where the person then allowed one app.
        private static func chosen() async -> Rig {
            let rig = Rig(
                accessibility: .denied, input: .available, control: .protectionOverride)
            await rig.coordinator.launched()
            rig.window.send(.chose(.openSettings(.accessibility)))
            await tick(rig)
            rig.permissions.set(.accessibility, .granted)
            rig.permissions.choose(["com.apple.TextEdit"])
            await tick(rig)
            return rig
        }

        // Lets the poll's sleep end, then waits until it sleeps again.
        private static func tick(_ rig: Rig) async {
            rig.sleeper.advance()
            await rig.sleeper.waitForPark()
        }

        @Test("allowing one app offers to go on with it, and announces nothing yet")
        func offered() async {
            let rig = await Self.chosen()

            let page = rig.window.updates.last
            #expect(page?.current == .accessibility)
            #expect(page?.panel.buttons.first?.action == .useChosenApps)
            #expect(page?.notice.isEmpty == true)
            #expect(rig.memory.load().awaiting == [.accessibility])
        }

        @Test("settling for the chosen apps goes on, is remembered and announced")
        func settled() async {
            let rig = await Self.chosen()

            rig.window.send(.chose(.useChosenApps))
            await Self.tick(rig)

            #expect(rig.presentedStep == .remoteLogin)
            #expect(rig.memory.load().deferred == [.fullAccess])
            #expect(rig.memory.load().awaiting.isEmpty)
            #expect(
                rig.window.updates.last?.notice.map(\.detail)
                    == ["Sashwire can now type and click in the apps you chose."])
        }

        @Test("full access instead finishes the step and is announced")
        func fullAccess() async {
            let rig = await Self.chosen()

            rig.permissions.chooseEveryApp()
            await Self.tick(rig)

            #expect(rig.presentedStep == .remoteLogin)
            #expect(rig.memory.load().deferred.isEmpty)
            #expect(rig.window.presented.last?.page.notice.count == 1)
        }

        // Chosen apps work, so nothing needs asking; the menu is how the
        // person asks for the choice again.
        @Test("a launch with chosen apps opens nothing; the menu offers full access again")
        func launchAndMenu() async {
            let record = SetupRecord(deferred: [.fullAccess], progress: .idle, awaiting: [])
            let rig = Rig(input: .available, record: record, control: .protectionOverride)
            rig.permissions.choose(["com.apple.TextEdit"])

            await rig.coordinator.launched()
            let atLaunch = rig.window.presented.count
            await rig.coordinator.openFromMenu()

            #expect(atLaunch == 0)
            #expect(rig.presentedStep == .accessibility)
            #expect(rig.memory.load().deferred.isEmpty)
        }
    }
}
