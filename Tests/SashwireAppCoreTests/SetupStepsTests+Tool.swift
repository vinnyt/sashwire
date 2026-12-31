import SashwireCore
import Testing

@testable import SashwireAppCore

extension SetupStepsTests {
    // The command-line tool's step: where it shows, when it is ✓, its
    // panel, and the launch rule and "Skip" that keep it from coming back.
    // It is optional, like Remote Login.
    @Suite("Setup steps: command-line tool")
    struct Tool {
        private static let granted = PermissionSnapshot(
            screenRecording: .granted, accessibility: .granted)

        // Screen Recording in effect, Remote Login on, the tool not
        // installed, nothing put off or announced, unless the test says
        // otherwise.
        private static func facts(
            screenRecording: ScreenRecordingState = .ready,
            input: InputSupport = .unavailable,
            deferred: Set<DeferrableStep> = [],
            tool: ToolStepState = .notInstalled,
            host: HostFacts = AppCoreFixtures.host,
            notice: GrantNotice = .empty
        ) -> SetupFacts {
            SetupFacts(
                screenRecording: screenRecording,
                reach: .noApps,
                input: input,
                deferred: deferred,
                remoteLogin: .accepting,
                commandLineTool: tool,
                settingsOpened: [],
                notice: notice,
                host: host
            )
        }

        // This Mac, with Sashwire opened where it was downloaded: macOS
        // runs it from a temporary copy (App Translocation).
        private static let translocatedHost = HostFacts(
            userName: "v", localHostName: "Vs-Mac", homeDirectory: "/Users/v",
            bundlePath: "/private/var/folders/x1/abc123/T/AppTranslocation/"
                + "6A1D9C2E-0F3B-4C5D-8E7F-9A0B1C2D3E4F/d/Sashwire.app",
            processID: 4242, controlPermission: .accessibility)

        // Whether a launch opens the window with everything granted and
        // the tool as given.
        private static func launchFocus(tool: ToolStepState, deferred: Set<DeferrableStep>)
            -> SetupFocus?
        {
            SetupRules.focus(
                for: .launch, permissions: granted,
                record: SetupRecord(deferred: deferred, progress: .idle, awaiting: []),
                input: .available, tool: tool)
        }

        // MARK: - The step

        @Test("the command-line tool's step comes after Remote Login and before Ready")
        func order() {
            let page = SetupSteps.page(
                for: Self.facts(screenRecording: .missing, input: .available))

            #expect(
                page.rows.map(\.step) == [
                    .screenRecording, .accessibility, .remoteLogin, .commandLineTool, .done,
                ]
            )
        }

        // Like Remote Login's, its Skip is a link beside the one prominent
        // button.
        @Test("a tool not installed is current once the steps above are done: Install… or Skip")
        func current() {
            let page = SetupSteps.page(for: Self.facts())

            #expect(page.rows.map(\.mark) == [.done, .done, .current, .upcoming])
            #expect(page.current == .commandLineTool)
            #expect(
                page.panel
                    == SetupPanel(
                        message: SetupText.message(
                            of: .commandLineTool, control: .accessibility),
                        detail: nil,
                        caution: nil,
                        commands: [],
                        iconNote: nil,
                        buttons: [
                            SetupButton(
                                title: "Install…", action: .installTool, emphasis: .prominent),
                            SetupButton(title: "Skip", action: .skip, emphasis: .link),
                        ],
                        readyMark: nil
                    )
            )
        }

        @Test("an installed tool is ✓, also before the steps above it are done")
        func installed() {
            let ready = SetupSteps.page(for: Self.facts(tool: .installed))
            let early = SetupSteps.page(
                for: Self.facts(screenRecording: .missing, tool: .installed))

            #expect(ready.rows.map(\.mark) == [.done, .done, .done, .current])
            #expect(ready.current == .done)
            #expect(early.rows.map(\.mark) == [.current, .done, .done, .upcoming])
        }

        // The same rules as the menu item's Install Command-Line Tool….
        @Test(
            "the tool counts as installed when the link is this copy's or Homebrew's",
            arguments: [
                (ToolInstallStep.alreadyInstalled, ToolStepState.installed),
                (.homebrewInstalled, .installed),
                (.blocked, .notInstalled),
                (.unavailable(.needsMove), .unavailable(.needsMove)),
                (.unavailable(.helperMissing), .unavailable(.helperMissing)),
                (.link(.create), .notInstalled),
                (.link(.replace), .notInstalled),
            ]
        )
        func state(step: ToolInstallStep, state: ToolStepState) {
            #expect(SetupRules.tool(step) == state)
        }

        // MARK: - A copy that can't install the tool

        // Install… could only fail, so the step says why instead, in the
        // alert's words, and offers only Skip.
        @Test(
            "the tool's step says why this copy can't install the tool, and offers only Skip",
            arguments: [ToolInstallProblem.needsMove, .helperMissing]
        )
        func unavailableStep(problem: ToolInstallProblem) {
            let page = SetupSteps.page(
                for: Self.facts(tool: .unavailable(problem), host: Self.translocatedHost))

            #expect(page.current == .commandLineTool)
            #expect(
                page.panel
                    == SetupPanel(
                        message: ToolInstallText.unavailable(problem).body,
                        detail: nil,
                        caution: nil,
                        commands: [],
                        iconNote: nil,
                        buttons: [SetupButton(title: "Skip", action: .skip, emphasis: .link)],
                        readyMark: nil
                    )
            )
        }

        // The helper's path in a translocated copy is temporary, and in a
        // damaged one it is missing: Ready offers no command to copy. Its
        // large title holds one line, so the alert's title goes there and
        // its body below, under a warning sign instead of the check.
        @Test(
            "Ready names no command for a copy that can't install the tool, and warns why",
            arguments: [ToolInstallProblem.needsMove, .helperMissing]
        )
        func unavailableReady(problem: ToolInstallProblem) {
            let page = SetupSteps.page(
                for: Self.facts(
                    deferred: [.commandLineTool], tool: .unavailable(problem),
                    host: Self.translocatedHost))

            #expect(page.current == .done)
            #expect(
                page.panel
                    == SetupPanel(
                        message: ToolInstallText.unavailable(problem).title,
                        detail: ToolInstallText.unavailable(problem).body,
                        caution: nil,
                        commands: [],
                        iconNote: SetupText.iconNote,
                        buttons: [SetupButton(title: "Done", action: .done, emphasis: .prominent)],
                        readyMark: .warning
                    )
            )
        }

        // A permission's notice can first appear on Ready; a warning there
        // isn't one to celebrate.
        @Test(
            "Ready celebrates a new notice only while this copy can install the tool",
            arguments: [
                (ToolStepState.installed, true), (.unavailable(.needsMove), false),
                (.unavailable(.helperMissing), false),
            ]
        )
        func readyCelebrates(tool: ToolStepState, expected: Bool) {
            let page = SetupSteps.page(
                for: Self.facts(
                    deferred: [.commandLineTool], tool: tool,
                    notice: GrantNotice(kinds: [.screenRecording], step: nil)))

            #expect(page.current == .done)
            #expect(page.celebrates == expected)
        }

        // MARK: - Skip

        // Skipped, the tool isn't on the PATH, so Ready gives its path.
        @Test("Ready names sashwire by its path after the tool's step was skipped")
        func readyAfterSkip() {
            let page = SetupSteps.page(for: Self.facts(deferred: [.commandLineTool]))

            #expect(
                page.panel.commands == [
                    "ssh v@Vs-Mac.local",
                    "~/Applications/Sashwire.app/Contents/Helpers/sashwire show Safari",
                ]
            )
        }

        @Test("\"Skip\" hides the command-line tool's step")
        func skipHides() {
            let page = SetupSteps.page(for: Self.facts(deferred: [.commandLineTool]))

            #expect(page.rows.map(\.step) == [.screenRecording, .remoteLogin, .done])
            #expect(page.current == .done)
        }

        @Test(
            "Skip puts off the command-line tool on its own step, and Remote Login on any other",
            arguments: [
                (SetupStep.commandLineTool, DeferrableStep.commandLineTool),
                (.remoteLogin, .remoteLogin),
                (.done, .remoteLogin),
            ]
        )
        func skipped(step: SetupStep, deferred: DeferrableStep) {
            #expect(SetupSteps.skipped(on: step) == deferred)
        }

        // Its menu item, Install Command-Line Tool…, stays for later.
        @Test("opening setup from the menu keeps the command-line tool's \"Skip\"")
        func menuKeepsSkip() {
            let before = SetupRecord(
                deferred: [.accessibility, .remoteLogin, .commandLineTool], progress: .idle,
                awaiting: [])

            let after = SetupRules.record(before, after: .menu, input: .available)

            #expect(after.deferred == [.commandLineTool])
        }

        @Test("closing the window on the tool's step puts it off as Skip does; elsewhere, nothing")
        func closedOn() {
            let fresh = SetupRecord.fresh
            let others: [SetupStep] = [
                .screenRecording, .reopen, .accessibility, .remoteLogin, .done,
            ]

            let closed = SetupRules.record(fresh, closedOn: .commandLineTool)

            #expect(closed.deferred == [.commandLineTool])
            #expect(Self.launchFocus(tool: .notInstalled, deferred: closed.deferred) == nil)
            for step in others {
                #expect(SetupRules.record(fresh, closedOn: step) == fresh)
            }
        }

        @Test("the command-line tool's \"Skip\" is stored as \"commandLineTool\"")
        func storedName() {
            let skipped = SetupRecord(deferred: [.commandLineTool], progress: .idle, awaiting: [])

            #expect(DeferrableStep.commandLineTool.rawValue == "commandLineTool")
            #expect(skipped.storedDeferred == ["commandLineTool"])
            #expect(
                SetupRecord(
                    storedDeferred: ["commandLineTool"], storedProgress: nil, storedAwaiting: [])
                    == skipped)
        }

        // MARK: - Launch

        @Test(
            "a launch opens setup in front for a tool that isn't installed and wasn't skipped",
            arguments: [
                ToolStepState.notInstalled, .unavailable(.needsMove), .unavailable(.helperMissing),
            ]
        )
        func launchOpens(tool: ToolStepState) {
            #expect(Self.launchFocus(tool: tool, deferred: []) == .front)
        }

        @Test(
            "a launch leaves setup closed once the tool is installed or its step skipped",
            arguments: [
                (ToolStepState.installed, Set<DeferrableStep>()),
                (.notInstalled, [.commandLineTool]),
                (.unavailable(.needsMove), [.commandLineTool]),
                (.installed, [.commandLineTool]),
            ] as [(ToolStepState, Set<DeferrableStep>)]
        )
        func launchStaysClosed(tool: ToolStepState, deferred: Set<DeferrableStep>) {
            #expect(Self.launchFocus(tool: tool, deferred: deferred) == nil)
        }
    }
}
