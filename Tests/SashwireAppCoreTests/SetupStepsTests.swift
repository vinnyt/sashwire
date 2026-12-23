import SashwireCore
import Testing

@testable import SashwireAppCore

@Suite("Setup steps")
struct SetupStepsTests {
    // A row as the tests compare it: which step, and its mark.
    private struct Line: Equatable, CustomStringConvertible {
        let step: SetupStep
        let mark: StepMark

        var description: String { "\(step) \(mark.rawValue)" }

        init(_ step: SetupStep, _ mark: StepMark) {
            self.step = step
            self.mark = mark
        }
    }

    // A fresh install: nothing granted, nothing chosen, Remote Login off,
    // the command-line tool not installed, nothing to announce.
    private static func facts(
        screenRecording: ScreenRecordingState = .missing,
        accessibility: Permission = .denied,
        input: InputSupport = .unavailable,
        deferred: Set<DeferrableStep> = [],
        remoteLogin: RemoteLoginState = .off,
        commandLineTool: ToolStepState = .notInstalled,
        settingsOpened: Set<PermissionKind> = []
    ) -> SetupFacts {
        SetupFacts(
            screenRecording: screenRecording,
            reach: ControlReach(accessibility),
            input: input,
            deferred: deferred,
            remoteLogin: remoteLogin,
            commandLineTool: commandLineTool,
            settingsOpened: settingsOpened,
            notice: .empty,
            host: AppCoreFixtures.host
        )
    }

    private static func lines(_ page: SetupPage) -> [Line] {
        page.rows.map { Line($0.step, $0.mark) }
    }

    private static func steps(_ page: SetupPage) -> [SetupStep] {
        page.rows.map(\.step)
    }

    // MARK: - Screen Recording

    @Test(
        "a fresh install starts at Screen Recording with Remote Login, the tool and Ready to come"
    )
    func freshInstall() {
        let page = SetupSteps.page(for: Self.facts())

        #expect(
            Self.lines(page) == [
                Line(.screenRecording, .current), Line(.remoteLogin, .upcoming),
                Line(.commandLineTool, .upcoming), Line(.done, .upcoming),
            ]
        )
        #expect(
            page.panel
                == SetupPanel(
                    message: "Sashwire needs Screen Recording to show your windows in a terminal.",
                    detail: nil,
                    caution: nil,
                    commands: [],
                    iconNote: nil,
                    buttons: [
                        SetupButton(
                            title: "Open System Settings", action: .openSettings(.screenRecording),
                            emphasis: .prominent)
                    ],
                    readyMark: nil
                )
        )
        #expect(page.current == .screenRecording)
    }

    @Test("the step after a Screen Recording grant reopens Sashwire")
    func reopenStep() {
        let page = SetupSteps.page(for: Self.facts(screenRecording: .needsReopen))

        #expect(
            Self.lines(page) == [
                Line(.screenRecording, .done), Line(.reopen, .current),
                Line(.remoteLogin, .upcoming), Line(.commandLineTool, .upcoming),
                Line(.done, .upcoming),
            ]
        )
        #expect(page.panel.message == "Sashwire needs to reopen to use Screen Recording.")
        #expect(
            page.panel.buttons == [
                SetupButton(title: "Reopen Sashwire", action: .reopen, emphasis: .prominent)
            ]
        )
    }

    // macOS may not report the grant until Sashwire reopens, so once System
    // Settings was opened for it the step offers to reopen, and Reopen is
    // the way forward.
    @Test("once System Settings was opened for Screen Recording, the step also offers Reopen")
    func fallbackReopenAfterSettingsOpened() {
        let page = SetupSteps.page(for: Self.facts(settingsOpened: [.screenRecording]))

        #expect(page.current == .screenRecording)
        #expect(page.panel.detail == "Turned it on? Reopen Sashwire to use it.")
        #expect(
            page.panel.buttons == [
                SetupButton(
                    title: "Open System Settings", action: .openSettings(.screenRecording),
                    emphasis: .standard),
                SetupButton(title: "Reopen Sashwire", action: .reopen, emphasis: .prominent),
            ]
        )
    }

    // Only opening Screen Recording's own page suggests a reopen.
    @Test("opening Accessibility's page doesn't offer Reopen on the Screen Recording step")
    func noReopenAfterOtherSettings() {
        let page = SetupSteps.page(for: Self.facts(settingsOpened: [.accessibility]))

        #expect(page.current == .screenRecording)
        #expect(page.panel.detail == nil)
        #expect(
            page.panel.buttons == [
                SetupButton(
                    title: "Open System Settings", action: .openSettings(.screenRecording),
                    emphasis: .prominent)
            ]
        )
    }

    // MARK: - Accessibility

    @Test("the Accessibility step is hidden while Sashwire has no input")
    func accessibilityHiddenWithoutInput() {
        let page = SetupSteps.page(for: Self.facts(accessibility: .denied, input: .unavailable))

        #expect(!Self.steps(page).contains(.accessibility))
    }

    // Putting a step off is a link beside its one prominent button.
    @Test("with input, Accessibility follows Screen Recording and can wait")
    func accessibilityStep() {
        let page = SetupSteps.page(for: Self.facts(screenRecording: .ready, input: .available))

        #expect(
            Self.lines(page) == [
                Line(.screenRecording, .done), Line(.accessibility, .current),
                Line(.remoteLogin, .upcoming), Line(.commandLineTool, .upcoming),
                Line(.done, .upcoming),
            ]
        )
        #expect(
            page.panel.message == SetupText.message(of: .accessibility, control: .accessibility))
        #expect(
            page.panel.buttons == [
                SetupButton(
                    title: "Open System Settings", action: .openSettings(.accessibility),
                    emphasis: .prominent),
                SetupButton(title: "Not now", action: .notNow, emphasis: .link),
            ]
        )
    }

    @Test("a granted Accessibility ticks off and Remote Login is next")
    func accessibilityGranted() {
        let page = SetupSteps.page(
            for: Self.facts(screenRecording: .ready, accessibility: .granted, input: .available))

        #expect(
            Self.lines(page) == [
                Line(.screenRecording, .done), Line(.accessibility, .done),
                Line(.remoteLogin, .current), Line(.commandLineTool, .upcoming),
                Line(.done, .upcoming),
            ]
        )
    }

    @Test("\"Not now\" hides the Accessibility step")
    func notNowHidesAccessibility() {
        let page = SetupSteps.page(for: Self.facts(input: .available, deferred: [.accessibility]))

        #expect(!Self.steps(page).contains(.accessibility))
    }

    // MARK: - Remote Login

    // A Remote Login check that hasn't answered yet counts as off.
    @Test(
        "Remote Login that is off or not yet checked is the next step",
        arguments: [RemoteLoginState.off, .unknown]
    )
    func remoteLoginStep(remoteLogin: RemoteLoginState) {
        let page = SetupSteps.page(
            for: Self.facts(screenRecording: .ready, remoteLogin: remoteLogin))

        #expect(Self.lines(page).contains(Line(.remoteLogin, .current)))
        #expect(
            page.panel.message == "Turn on Remote Login so you can connect to this Mac over SSH."
        )
        #expect(
            page.panel.buttons == [
                SetupButton(
                    title: "Open Sharing Settings", action: .openSettings(.sharing),
                    emphasis: .prominent),
                SetupButton(title: "Skip", action: .skip, emphasis: .link),
            ]
        )
    }

    @Test("\"Skip\" hides the Remote Login step")
    func skipHidesRemoteLogin() {
        let page = SetupSteps.page(for: Self.facts(deferred: [.remoteLogin]))

        #expect(!Self.steps(page).contains(.remoteLogin))
    }

    @Test("a later step can tick off before the current one")
    func laterStepCanTickFirst() {
        let page = SetupSteps.page(
            for: Self.facts(screenRecording: .missing, remoteLogin: .accepting))

        #expect(
            Self.lines(page) == [
                Line(.screenRecording, .current), Line(.remoteLogin, .done),
                Line(.commandLineTool, .upcoming), Line(.done, .upcoming),
            ]
        )
    }

    // MARK: - Ready

    // Each command shows in its own box, to copy whole.
    @Test("with everything on, Ready says how to connect")
    func ready() {
        let page = SetupSteps.page(
            for: Self.facts(
                screenRecording: .ready, remoteLogin: .accepting, commandLineTool: .installed))

        #expect(
            Self.lines(page) == [
                Line(.screenRecording, .done), Line(.remoteLogin, .done),
                Line(.commandLineTool, .done), Line(.done, .current),
            ]
        )
        #expect(
            page.panel
                == SetupPanel(
                    message: "Sashwire is ready.",
                    detail: "Connect from another computer:",
                    caution: nil,
                    commands: ["ssh v@Vs-Mac.local", "sashwire show Safari"],
                    iconNote: SetupText.iconNote,
                    buttons: [SetupButton(title: "Done", action: .done, emphasis: .prominent)],
                    readyMark: .ready
                )
        )
        #expect(page.current == .done)
    }

    // MARK: - Rows and permissions

    @Test("each row carries its step's title and reason")
    func rowsCarryText() {
        let page = SetupSteps.page(for: Self.facts(screenRecording: .needsReopen))

        for row in page.rows {
            #expect(row.title == SetupText.title(of: row.step, control: .accessibility))
            #expect(row.reason == SetupText.reason(of: row.step))
        }
    }

    @Test(
        "each privacy pane names its permission; Sharing names none",
        arguments: [
            (SettingsPane.screenRecording, PermissionKind.screenRecording),
            (.accessibility, .accessibility),
            (.sharing, nil),
        ] as [(SettingsPane, PermissionKind?)]
    )
    func panePermission(pane: SettingsPane, kind: PermissionKind?) {
        #expect(pane.permission == kind)
    }

    @Test(
        "each permission has its own step",
        arguments: [
            (PermissionKind.screenRecording, SetupStep.screenRecording),
            (.accessibility, .accessibility),
        ]
    )
    func permissionStep(kind: PermissionKind, step: SetupStep) {
        #expect(kind.step == step)
    }
}
