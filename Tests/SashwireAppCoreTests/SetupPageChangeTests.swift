import SashwireCore
import Testing

@testable import SashwireAppCore

@Suite("Setup page change")
struct SetupPageChangeTests {
    private static func page(
        screenRecording: ScreenRecordingState, remoteLogin: RemoteLoginState = .off,
        settingsOpened: Set<PermissionKind> = []
    ) -> SetupPage {
        SetupSteps.page(
            for: SetupFacts(
                screenRecording: screenRecording, reach: .everyApp, input: .available,
                deferred: [], remoteLogin: remoteLogin, commandLineTool: .notInstalled,
                settingsOpened: settingsOpened, notice: .empty, host: AppCoreFixtures.host))
    }

    @Test("a step that is finished ticks off, the next one opens, and the rest only move")
    func nextStep() {
        let change = SetupPageChange(
            from: Self.page(screenRecording: .missing), to: Self.page(screenRecording: .ready))

        #expect(change.finished == [.screenRecording])
        #expect(change.unchanged == [.accessibility, .commandLineTool, .done])
    }

    @Test("the current step's card changes with its buttons")
    func sameStep() {
        let change = SetupPageChange(
            from: Self.page(screenRecording: .missing),
            to: Self.page(screenRecording: .missing, settingsOpened: [.screenRecording]))

        #expect(change.finished.isEmpty)
        #expect(!change.unchanged.contains(.screenRecording))
        #expect(change.unchanged.contains(.remoteLogin))
    }

    @Test("a step that only now shows, or is already ticked, isn't finished anew")
    func newStep() {
        let change = SetupPageChange(
            from: Self.page(screenRecording: .missing),
            to: Self.page(screenRecording: .needsReopen))

        #expect(change.finished == [.screenRecording])
        #expect(!change.unchanged.contains(.reopen))
    }
}
