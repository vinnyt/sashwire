import Testing

@testable import SashwireAppCore

@Suite("Setup text")
struct SetupTextTests {
    private static let helper = "~/Applications/Sashwire.app/Contents/Helpers/sashwire"

    // AppCoreFixtures.host with another local host name.
    private static func host(named name: String?) -> HostFacts {
        let host = AppCoreFixtures.host
        return HostFacts(
            userName: host.userName,
            localHostName: name,
            homeDirectory: host.homeDirectory,
            bundlePath: host.bundlePath,
            processID: host.processID,
            controlPermission: host.controlPermission
        )
    }

    // MARK: - Rows

    @Test(
        "each step's row has a title and says why Sashwire needs it",
        arguments: [
            (SetupStep.screenRecording, "Screen Recording", "to show your windows"),
            (.reopen, "Reopen Sashwire", "to start using Screen Recording"),
            (.accessibility, "Accessibility", "to type, click and resize"),
            (.remoteLogin, "Remote Login", "to connect over SSH"),
            (.commandLineTool, "Command-line tool", "to run sashwire over SSH"),
            (.done, "Ready", ""),
        ]
    )
    func rowText(step: SetupStep, title: String, reason: String) {
        #expect(SetupText.title(of: step, control: .accessibility) == title)
        #expect(SetupText.reason(of: step) == reason)
    }

    @Test(
        "each step mark has a plain spoken name",
        arguments: [
            (StepMark.done, "Done"), (.current, "Current step"), (.upcoming, "To do"),
        ]
    )
    func spokenMarks(mark: StepMark, name: String) {
        #expect(SetupText.spokenName(of: mark) == name)
    }

    // Ready's check reads as the current step, as it always has.
    @Test(
        "Ready's large mark has a plain spoken name",
        arguments: [(ReadyMark.ready, "Current step"), (.warning, "Warning")]
    )
    func spokenReadyMarks(mark: ReadyMark, name: String) {
        #expect(SetupText.spokenName(of: mark) == name)
    }

    @Test("the subtitle says how many steps there are and which one is current")
    func subtitle() {
        #expect(SetupText.subtitle(step: 2, of: 3) == "3 quick steps · Step 2 of 3")
    }

    // VoiceOver reads a one-line row as one element: its mark's name, its
    // name, then its caption, if any.
    @Test(
        "a one-line row is spoken as its mark, its name and its caption",
        arguments: [
            (StepMark.done, SetupStep.screenRecording, "Done: Screen Recording"),
            (.upcoming, .remoteLogin, "To do: Remote Login, to connect over SSH"),
            (.upcoming, .done, "To do: Ready"),
        ]
    )
    func spokenRow(mark: StepMark, step: SetupStep, spoken: String) {
        let row = SetupRow(
            step: step, mark: mark, title: SetupText.title(of: step, control: .accessibility),
            reason: SetupText.reason(of: step), limit: nil, number: 1)

        #expect(SetupText.spokenRow(row) == spoken)
    }

    // The person looks for this name in System Settings.
    @Test(
        "the Accessibility step has the name this macOS gives it",
        arguments: [
            ControlPermission.accessibility, .deviceControl, .protectionOverride,
        ]
    )
    func accessibilityName(control: ControlPermission) {
        let name = control.settingsName

        #expect(SetupText.title(of: .accessibility, control: control) == name)
        #expect(
            SetupText.notice(for: [.accessibility], control: control, reach: .everyApp).map(
                \.headline)
                == ["\(name) is on."])
    }

    // Nothing works until setup is finished, Accessibility included.
    @Test(
        "before macOS 27.3 the Accessibility step says Sashwire can't be used without it",
        arguments: [ControlPermission.accessibility, .deviceControl]
    )
    func accessibilityMessage(control: ControlPermission) {
        #expect(
            SetupText.message(of: .accessibility, control: control)
                == "Sashwire needs \(control.settingsName) to type and click into windows for you, "
                + "and to resize the one you show to fit your terminal. "
                + "It can't be used until this is on.")
    }

    // From macOS 27.3 the person can also allow single apps, which works
    // for those apps alone.
    @Test("from macOS 27.3 the step recommends full access, and says why")
    func fullAccessMessage() {
        #expect(
            SetupText.message(of: .accessibility, control: .protectionOverride)
                == "Sashwire needs this to type, click and resize in the windows you show. Full "
                + "access is best: it works in every app, and in their Open and Save panels.")
    }

    @Test("the command-line tool's step says what it does for SSH, and its button installs it")
    func toolText() {
        #expect(
            SetupText.message(of: .commandLineTool, control: .accessibility)
                == "Install the sashwire command so you can run it by name after you ssh in.")
        #expect(SetupText.label(of: .installTool) == "Install…")
        #expect(SetupText.label(of: .skip) == "Skip")
    }

    // The notch or a full menu bar can hide the icon, and macOS 26 lets
    // people turn it off; Sashwire can't tell either, so Ready always
    // says where the icon is and how to bring it back.
    @Test("Ready's note says where the menu bar icon is and how to make it visible")
    func iconNote() {
        let note = """
            Sashwire's icon, a circle, is usually in the menu bar near the clock. \
            If you can't see it, the menu bar may be full: quit another menu bar app \
            or hide its icon, then hold ⌘ and drag Sashwire's icon right, toward the \
            clock. From macOS 26, also check that Sashwire is on in System Settings › \
            Menu Bar, under Allow in the Menu Bar. To see this again, open Sashwire again.
            """

        #expect(SetupText.iconNote == note)
    }

    // MARK: - Grant notice

    // The notice draws a symbol instead of "✓", and puts each sentence on
    // its own line.
    @Test(
        "a permission just turned on is announced as what came on, then what that allows",
        arguments: [
            (
                Set([PermissionKind.screenRecording]),
                [
                    GrantLine(
                        headline: "Screen Recording is on.",
                        detail: "Sashwire can now show your windows.")
                ]
            ),
            (
                [.accessibility],
                [
                    GrantLine(
                        headline: "Accessibility is on.",
                        detail: "Sashwire can now type and click for you.")
                ]
            ),
            ([], []),
        ] as [(Set<PermissionKind>, [GrantLine])]
    )
    func grantNotice(kinds: Set<PermissionKind>, notice: [GrantLine]) {
        #expect(SetupText.notice(for: kinds, control: .accessibility, reach: .everyApp) == notice)
    }

    @Test("two permissions turned on at once are announced one line each, Screen Recording first")
    func grantNoticeForBoth() {
        #expect(
            SetupText.notice(
                for: [.accessibility, .screenRecording], control: .accessibility, reach: .everyApp
            ).map(\.headline) == [
                "Screen Recording is on.", "Accessibility is on.",
            ]
        )
    }

    @Test("VoiceOver reads a notice line's two sentences in order")
    func spokenGrantLine() {
        #expect(
            SetupText.notice(for: [.screenRecording], control: .accessibility, reach: .everyApp)
                .map(\.spoken) == [
                    "Screen Recording is on. Sashwire can now show your windows."
                ]
        )
    }

    // MARK: - System Settings

    @Test("each settings pane opens at its own System Settings address")
    func paneAddresses() {
        #expect(
            SettingsPane.screenRecording.address
                == "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
        )
        #expect(
            SettingsPane.accessibility.address
                == "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        )
        #expect(
            SettingsPane.sharing.address
                == "x-apple.systempreferences:com.apple.Sharing-Settings.extension"
        )
    }

    // MARK: - Connecting

    // A path under the home folder starts with ~/; a path a shell would
    // split or expand is single-quoted after it.
    @Test(
        "the helper's command is its path as a shell word, shortened under the home folder",
        arguments: [
            (
                "/Users/v/Applications/Sashwire.app", "/Users/v",
                "~/Applications/Sashwire.app/Contents/Helpers/sashwire"
            ),
            (
                "/Applications/Sashwire.app", "/Users/v",
                "/Applications/Sashwire.app/Contents/Helpers/sashwire"
            ),
            (
                "/Users/vx/Sashwire.app", "/Users/v",
                "/Users/vx/Sashwire.app/Contents/Helpers/sashwire"
            ),
            (
                "/Users/v/My Apps/Sashwire.app", "/Users/v",
                "~/'My Apps/Sashwire.app/Contents/Helpers/sashwire'"
            ),
            (
                "/Users/v/O'Brien/Sashwire.app", "/Users/v",
                "~/'O'\\''Brien/Sashwire.app/Contents/Helpers/sashwire'"
            ),
            (
                "/Applications/Sashwire.app", "",
                "/Applications/Sashwire.app/Contents/Helpers/sashwire"
            ),
        ]
    )
    func helperCommand(bundlePath: String, homeDirectory: String, command: String) {
        #expect(
            SetupText.helperCommand(bundlePath: bundlePath, homeDirectory: homeDirectory) == command
        )
    }

    // Without the command-line tool, `sashwire` runs only by its path.
    @Test("the Ready step lists the commands that connect from another computer")
    func connectCommands() {
        #expect(
            SetupText.connectCommands(AppCoreFixtures.host, tool: .notInstalled) == [
                "ssh v@Vs-Mac.local", "\(Self.helper) show Safari",
            ]
        )
    }

    @Test("once the command-line tool is installed, Ready runs sashwire by name")
    func connectCommandsByName() {
        #expect(
            SetupText.connectCommands(AppCoreFixtures.host, tool: .installed) == [
                "ssh v@Vs-Mac.local", "sashwire show Safari",
            ]
        )
    }

    // Its helper's path is temporary or missing, so nothing would keep
    // working.
    @Test(
        "for a copy that can't install the command-line tool, Ready lists no command",
        arguments: [ToolInstallProblem.needsMove, .helperMissing]
    )
    func connectCommandsUnavailable(problem: ToolInstallProblem) {
        #expect(SetupText.connectCommands(AppCoreFixtures.host, tool: .unavailable(problem)) == [])
    }

    @Test(
        "without a local host name the ssh command names the Mac in words",
        arguments: [nil, ""] as [String?]
    )
    func connectCommandsWithoutHostName(name: String?) {
        #expect(
            SetupText.connectCommands(Self.host(named: name), tool: .notInstalled) == [
                "ssh v@<this Mac's name>", "\(Self.helper) show Safari",
            ]
        )
    }

    // The button copies the whole command, which VoiceOver hears.
    @Test("a command's Copy button says Copy, then Copied, and names what it copies")
    func copyText() {
        #expect(SetupText.copyTitle == "Copy")
        #expect(SetupText.copiedTitle == "Copied")
        #expect(SetupText.spokenCopy(of: "ssh v@Vs-Mac.local") == "Copy ssh v@Vs-Mac.local")
    }

    // MARK: - Window and helper

    @Test("the window and drag helper titles")
    func titles() {
        #expect(SetupText.windowTitle == "Set up Sashwire")
        #expect(SetupText.helperTitle == "Sashwire")
    }
}
