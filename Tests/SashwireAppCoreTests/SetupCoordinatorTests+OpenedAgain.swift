import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

extension SetupCoordinatorTests {
    // Opening Sashwire again while it runs, from Finder, Spotlight or
    // `open`, brings the setup window forward, so Ready's note on the menu
    // bar icon can be read while the notch or a full menu bar hides the
    // icon.
    @MainActor
    @Suite("Setup coordinator: opened again", .timeLimit(.minutes(1)))
    struct OpenedAgain {
        // Everything granted, Remote Login on and the tool linked: setup
        // is done, and a launch leaves the window closed.
        private static func doneRig(record: SetupRecord = .fresh) -> Rig {
            Rig(record: record, probes: [.accepted])
        }

        @Test("opening Sashwire again shows Ready, with its note on the menu bar icon")
        func showsReady() async {
            let rig = Self.doneRig()

            await rig.coordinator.openedAgain()

            #expect(rig.presentedStep == .done)
            #expect(rig.window.presented.last?.page.panel.iconNote == SetupText.iconNote)
        }

        // The CLI's background `open -g` can reopen a running copy too,
        // and must not take focus from the person at the Mac.
        @Test("opening Sashwire again brings the window to the front, without focus")
        func comesToFront() async {
            let rig = Self.doneRig()

            await rig.coordinator.openedAgain()

            #expect(rig.focuses == [.front])
        }

        @Test("opening Sashwire again forgets neither Not now nor Skip")
        func keepsChoices() async {
            let rig = Self.doneRig(record: SetupCoordinatorTests.bothPutOff)

            await rig.coordinator.openedAgain()

            #expect(rig.memory.saved.last?.deferred == [.accessibility, .remoteLogin])
        }

        @Test("opening Sashwire again while the window is open brings it to the front again")
        func whileOpen() async {
            let rig = Self.doneRig()
            await rig.coordinator.openFromMenu()

            await rig.coordinator.openedAgain()

            #expect(rig.focuses == [.focused, .front])
        }
    }
}
