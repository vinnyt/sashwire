import SashwireCore

/// The setup window's and drag helper's text.
///
/// Setup's text appears only in AppKit labels, never in a terminal.
public enum SetupText {
    /// The setup window's title.
    public static let windowTitle = "Set up Sashwire"

    /// The drag helper's title.
    public static let helperTitle = "Sashwire"

    /// What the drag helper asks, beside Sashwire's icon. Setup never asks
    /// macOS for a permission, so Sashwire is listed only once the person
    /// adds it.
    public static let helperAction = "Drag this icon into the list, then turn Sashwire on."

    /// The drag helper's quieter line, under `helperAction`.
    public static let helperHint = "Already listed? Just turn it on."

    /// How VoiceOver names the drag helper's icon.
    public static let helperIconName = "Sashwire.app, drag into the list"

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

    // Under Ready's message, above the commands that connect.
    static let connectDetail = "Connect from another computer:"

    // On Ready, under the commands. The notch or a full menu bar can hide
    // the icon, and macOS 26 lets people turn it off; Sashwire can't tell
    // either (docs/research/2026-12-12-menu-bar-icon.md), so this says it
    // every time. A hidden icon can't be dragged, so room comes first.
    static let iconNote = """
        Sashwire's icon, a circle, is usually in the menu bar near the clock. \
        If you can't see it, the menu bar may be full: quit another menu bar app \
        or hide its icon, then hold ⌘ and drag Sashwire's icon right, toward the \
        clock. On macOS 26, also check that Sashwire is on in System Settings › \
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
    static func notice(for kinds: Set<PermissionKind>) -> [GrantLine] {
        PermissionKind.allCases.filter(kinds.contains).map(grantLine)
    }

    // The row's name for `step`.
    static func title(of step: SetupStep) -> String {
        switch step {
        case .screenRecording:
            "Screen Recording"
        case .reopen:
            "Reopen Sashwire"
        case .accessibility:
            "Accessibility"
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
    static func message(of step: SetupStep) -> String {
        switch step {
        case .screenRecording:
            "Sashwire needs Screen Recording to show your windows in a terminal."
        case .reopen:
            "Sashwire needs to reopen to use Screen Recording."
        case .accessibility:
            "Sashwire needs Accessibility to type and click into windows for you, "
                + "and to resize the one you show to fit your terminal. "
                + "It can't be used until this is on."
        case .remoteLogin:
            "Turn on Remote Login so you can connect to this Mac over SSH."
        case .commandLineTool:
            "Install the sashwire command so you can run it by name after you ssh in."
        case .done:
            "Sashwire is ready."
        }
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

    // The notice's line once `kind` is on.
    private static func grantLine(_ kind: PermissionKind) -> GrantLine {
        switch kind {
        case .screenRecording:
            GrantLine(
                headline: "Screen Recording is on.", detail: "Sashwire can now show your windows.")
        case .accessibility:
            GrantLine(
                headline: "Accessibility is on.",
                detail: "You can now type and click into windows.")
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
