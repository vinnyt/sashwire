import SashwireCore
import Testing

@testable import SashwireAppCore

extension SetupStepsTests {
    // Ready's note on the menu bar icon: where it is, and how to make it
    // visible when the notch or a full menu bar hides it. Ready's whole
    // panel is in SetupStepsTests.ready() and, for a copy that can't
    // install the tool, Tool.unavailableReady(problem:).
    @Suite("Setup steps: the menu bar icon's note")
    struct Icon {
        // Facts with Screen Recording, Accessibility (with input), Remote
        // Login and the tool as given; nothing put off or announced.
        private static func facts(
            screenRecording: ScreenRecordingState = .ready,
            accessibility: Permission = .granted,
            remoteLogin: RemoteLoginState = .accepting,
            tool: ToolStepState = .installed
        ) -> SetupFacts {
            SetupFacts(
                screenRecording: screenRecording,
                reach: ControlReach(accessibility),
                input: .available,
                deferred: [],
                remoteLogin: remoteLogin,
                commandLineTool: tool,
                settingsOpened: [],
                notice: .empty,
                host: AppCoreFixtures.host
            )
        }

        // Every other step's panel asks for that step alone.
        @Test(
            "no step before Ready says where the menu bar icon is",
            arguments: [
                (SetupStep.screenRecording, Self.facts(screenRecording: .missing)),
                (.reopen, Self.facts(screenRecording: .needsReopen)),
                (.accessibility, Self.facts(accessibility: .denied)),
                (.remoteLogin, Self.facts(remoteLogin: .off)),
                (.commandLineTool, Self.facts(tool: .notInstalled)),
            ]
        )
        func onlyOnReady(step: SetupStep, facts: SetupFacts) {
            let page = SetupSteps.page(for: facts)

            #expect(page.current == step)
            #expect(page.panel.iconNote == nil)
        }

        @Test("Ready says where the menu bar icon is")
        func onReady() {
            let page = SetupSteps.page(for: Self.facts())

            #expect(page.current == .done)
            #expect(page.panel.iconNote == SetupText.iconNote)
        }
    }
}
