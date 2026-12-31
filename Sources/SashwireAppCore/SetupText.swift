import SashwireCore

/// The setup window's and drag helper's text.
///
/// Setup's text appears only in AppKit labels, never in a terminal.
public enum SetupText {
    /// The setup window's title.
    public static let windowTitle = "Set up Sashwire"

    /// The drag helper's title.
    public static let helperTitle = "Sashwire"

    /// How VoiceOver names `mark`, which is drawn as a symbol.
    public static func spokenName(of mark: StepMark) -> String {
        switch mark {
        case .done:
            "Done"
        case .current:
            "Current step"
        case .upcoming:
            "To do"
        }
    }

    /// How VoiceOver names Ready's large mark: the check reads as the
    /// current step, as Ready's row does.
    public static func spokenName(of mark: ReadyMark) -> String {
        switch mark {
        case .ready:
            spokenName(of: StepMark.current)
        case .warning:
            "Warning"
        }
    }

    /// How VoiceOver reads a one-line row as one element: its mark's name,
    /// its name, then its caption, if any, such as "To do: Remote Login,
    /// to connect over SSH".
    public static func spokenRow(_ row: SetupRow) -> String {
        let named = spokenName(of: row.mark) + markGap + row.title
        guard let caption = row.caption else {
            return named
        }

        return named + captionGap + caption
    }

    /// A command's Copy button.
    public static let copyTitle = "Copy"

    /// A command's Copy button for a moment after it copied.
    public static let copiedTitle = "Copied"

    // Under the Screen Recording step once System Settings was opened for
    // it.
    static let reopenDetail = "Turned it on? Reopen Sashwire to use it."

    // The control step once the person allowed single apps, which macOS
    // offers from 27.3: what that leaves out, then both ways on.
    static let chosenAppsMessage =
        "Sashwire can control only the apps you chose. Other apps, and every Open and Save "
        + "panel, will be view-only."
    static let chosenAppsDetail =
        "To add an app, click ⓘ beside Sashwire in System Settings and set the app to Always. "
        + "For everything, give it full access there."

    // Under Ready's message, above the commands that connect.
    static let connectDetail = "Connect from another computer:"

    // On Ready, under the commands. The notch or a full menu bar can hide
    // the icon, and from macOS 26 people can turn it off; Sashwire can't tell
    // either (docs/research/2026-12-12-menu-bar-icon.md), so this says it
    // every time. A hidden icon can't be dragged, so room comes first.
    static let iconNote = """
        Sashwire's icon, a circle, is usually in the menu bar near the clock. \
        If you can't see it, the menu bar may be full: quit another menu bar app \
        or hide its icon, then hold ⌘ and drag Sashwire's icon right, toward the \
        clock. From macOS 26, also check that Sashwire is on in System Settings › \
        Menu Bar, under Allow in the Menu Bar. To see this again, open Sashwire again.
        """

    private static let unnamedMac = "<this Mac's name>"
    private static let localDomain = ".local"
    private static let showExample = " show Safari"

    // The command-line tool's name, which runs it once it is installed.
    private static let toolName = "sashwire"
    private static let wordGap = " "
    private static let markGap = ": "
    private static let captionGap = ", "

    // A path a shell takes as one word, without quotes, holds only these.
    private static let shellSafe = Set(
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-+/")
    private static let homePrefix = "~/"
    private static let pathSeparator = "/"
    private static let quote = "'"

    // A quote inside single quotes: close them, an escaped quote, reopen.
    private static let escapedQuote = #"'\''"#

    // Under the window's title: how many steps there are and which one is
    // current. Screen Recording and Ready always show, so there are at
    // least two.
    static func subtitle(step: Int, of count: Int) -> String {
        "\(count) quick steps · Step \(step) of \(count)"
    }

    // The notice for the permissions in `kinds`, one line each in
    // `PermissionKind` order; empty when there are none.
    static func notice(
        for kinds: Set<PermissionKind>, control: ControlPermission, reach: ControlReach
    ) -> [GrantLine] {
        PermissionKind.allCases.filter(kinds.contains).map {
            grantLine($0, control: control, reach: reach)
        }
    }

    // What the done row for the permission to control apps adds.
    static func limit(of reach: ControlReach) -> String? {
        reach == .chosenApps ? "chosen apps only" : nil
    }

    // The row's name for `step`. Accessibility has the name this macOS
    // gives it, which the person looks for in System Settings.
    static func title(of step: SetupStep, control: ControlPermission) -> String {
        switch step {
        case .screenRecording:
            "Screen Recording"
        case .reopen:
            "Reopen Sashwire"
        case .accessibility:
            control.settingsName
        case .remoteLogin:
            "Remote Login"
        case .commandLineTool:
            "Command-line tool"
        case .done:
            "Ready"
        }
    }

    // Why Sashwire needs `step`, beside its name; empty for Ready.
    static func reason(of step: SetupStep) -> String {
        switch step {
        case .screenRecording:
            "to show your windows"
        case .reopen:
            "to start using Screen Recording"
        case .accessibility:
            "to type, click and resize"
        case .remoteLogin:
            "to connect over SSH"
        case .commandLineTool:
            "to run sashwire over SSH"
        case .done:
            ""
        }
    }

    // The panel's message while `step` is current.
    static func message(of step: SetupStep, control: ControlPermission) -> String {
        switch step {
        case .screenRecording:
            "Sashwire needs Screen Recording to show your windows in a terminal."
        case .reopen:
            "Sashwire needs to reopen to use Screen Recording."
        case .accessibility:
            controlMessage(control)
        case .remoteLogin:
            "Turn on Remote Login so you can connect to this Mac over SSH."
        case .commandLineTool:
            "Install the sashwire command so you can run it by name after you ssh in."
        case .done:
            "Sashwire is ready."
        }
    }

    // What to know before `step`: the permission to control apps lets
    // whoever holds this user's SSH login do so too. From macOS 27.3 full
    // access also covers data Sashwire doesn't need, as macOS grants it
    // all together.
    static func caution(for step: SetupStep, control: ControlPermission) -> SetupCaution? {
        guard step == .accessibility else {
            return nil
        }

        let covers =
            switch control {
            case .accessibility, .deviceControl:
                "Sashwire acts only on windows you show, but that limit is its own: macOS can't "
                    + "enforce it. "
            case .protectionOverride:
                "Full access also covers your messages, mail, photos and browsing, which Sashwire "
                    + "doesn't need. It acts only on windows you show, but macOS can't enforce "
                    + "that. "
            }
        return SetupCaution(
            headline: "This is a powerful permission",
            detail: covers
                + "Anyone who can sign in to this Mac over SSH as you will be able to see and "
                + "control its windows. You can turn it off at any time in System Settings.")
    }

    // The label of the button that does `action`.
    static func label(of action: SetupAction) -> String {
        switch action {
        case .openSettings(.sharing):
            "Open Sharing Settings"
        case .openSettings:
            "Open System Settings"
        case .reopen:
            "Reopen Sashwire"
        case .notNow:
            "Not now"
        case .useChosenApps:
            "Use Chosen Apps"
        case .skip:
            "Skip"
        case .installTool:
            "Install…"
        case .done:
            "Done"
        }
    }

    /// How VoiceOver names the Copy button beside `command`: what it
    /// copies.
    public static func spokenCopy(of command: String) -> String {
        copyTitle + wordGap + command
    }

    // The commands that connect, on Ready, each copied whole. Once the
    // command-line tool is installed, `sashwire` runs by name; otherwise
    // by the path of the CLI inside the bundle:
    //
    //     ssh v@Vs-Mac.local
    //     sashwire show Safari
    //     ~/Applications/Sashwire.app/Contents/Helpers/sashwire show Safari
    //
    // None for a copy that can't install the tool: its CLI's path is
    // temporary or missing, so nothing would keep working.
    static func connectCommands(_ host: HostFacts, tool: ToolStepState) -> [String] {
        let command: String
        switch tool {
        case .installed:
            command = toolName
        case .notInstalled:
            command = helperCommand(bundlePath: host.bundlePath, homeDirectory: host.homeDirectory)
        case .unavailable:
            return []
        }

        return ["ssh \(host.userName)@\(macName(host))", command + showExample]
    }

    // The CLI inside the bundle at `bundlePath` as one shell word: under
    // the home folder it starts with `~/`, and the rest is single-quoted
    // when a shell would split or expand it.
    //
    //     /Users/v/My Apps/Sashwire.app -> ~/'My Apps/Sashwire.app/Contents/Helpers/sashwire'
    static func helperCommand(bundlePath: String, homeDirectory: String) -> String {
        let path = bundlePath + BundleLayout.helperPath
        let home = homeDirectory + pathSeparator
        guard !homeDirectory.isEmpty, path.hasPrefix(home) else {
            return shellWord(path)
        }

        return homePrefix + shellWord(String(path.dropFirst(home.count)))
    }

    // Why Sashwire needs the permission to control apps. From macOS 27.3
    // the person can also allow single apps, so it says what full access
    // adds.
    private static func controlMessage(_ control: ControlPermission) -> String {
        switch control {
        case .accessibility, .deviceControl:
            "Sashwire needs \(control.settingsName) to type and click into windows for you, "
                + "and to resize the one you show to fit your terminal. "
                + "It can't be used until this is on."
        case .protectionOverride:
            "Sashwire needs this to type, click and resize in the windows you show. Full access "
                + "is best: it works in every app, and in their Open and Save panels."
        }
    }

    // The notice's line once `kind` is on.
    private static func grantLine(
        _ kind: PermissionKind, control: ControlPermission, reach: ControlReach
    ) -> GrantLine {
        switch kind {
        case .screenRecording:
            GrantLine(
                headline: "Screen Recording is on.", detail: "Sashwire can now show your windows.")
        case .accessibility:
            GrantLine(
                headline: "\(control.settingsName) is on.",
                detail: reach == .chosenApps
                    ? "Sashwire can now type and click in the apps you chose."
                    : "Sashwire can now type and click for you.")
        }
    }

    // `.local` names this Mac on the local network; without a local host
    // name, the line says what to type instead.
    private static func macName(_ host: HostFacts) -> String {
        guard let name = host.localHostName, !name.isEmpty else {
            return unnamedMac
        }

        return name + localDomain
    }

    private static func shellWord(_ text: String) -> String {
        guard text.contains(where: { !shellSafe.contains($0) }) else {
            return text
        }

        return quote + text.replacing(quote, with: escapedQuote) + quote
    }
}
