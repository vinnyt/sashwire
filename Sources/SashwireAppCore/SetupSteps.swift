import SashwireCore

/// A System Settings page setup opens.
public enum SettingsPane: Equatable, Sendable {
    /// Privacy & Security › Screen & System Audio Recording.
    case screenRecording

    /// Privacy & Security › Accessibility.
    case accessibility

    /// General › Sharing, where Remote Login is.
    case sharing

    /// The page's `x-apple.systempreferences` URL.
    public var address: String {
        switch self {
        case .screenRecording:
            "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
        case .accessibility:
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        case .sharing:
            "x-apple.systempreferences:com.apple.Sharing-Settings.extension"
        }
    }

    // The permission the page grants. Remote Login isn't one, so Sharing
    // has none.
    var permission: PermissionKind? {
        switch self {
        case .screenRecording:
            .screenRecording
        case .accessibility:
            .accessibility
        case .sharing:
            nil
        }
    }
}

/// A step the person can put off. Raw values are stored in the app's
/// defaults and never change.
public enum DeferrableStep: String, CaseIterable, Equatable, Sendable {
    /// Accessibility, put off with "Not now".
    case accessibility

    /// Remote Login, put off with "Skip".
    case remoteLogin

    /// The command-line tool, put off with "Skip".
    case commandLineTool
}

/// Facts about this Mac and this copy of Sashwire.app that setup shows or
/// relaunches with.
public struct HostFacts: Equatable, Sendable {
    /// The short name of the user running Sashwire.app, such as `v`.
    public let userName: String

    /// The Mac's local host name without `.local`, such as `Vs-Mac`, if
    /// known.
    public let localHostName: String?

    /// The user's home folder, such as `/Users/v`.
    public let homeDirectory: String

    /// Sashwire.app's path, such as `/Users/v/Applications/Sashwire.app`.
    public let bundlePath: String

    /// This copy's process ID.
    public let processID: Int32

    /// Facts as read from macOS.
    public init(
        userName: String,
        localHostName: String?,
        homeDirectory: String,
        bundlePath: String,
        processID: Int32
    ) {
        self.userName = userName
        self.localHostName = localHostName
        self.homeDirectory = homeDirectory
        self.bundlePath = bundlePath
        self.processID = processID
    }
}

// Whether Screen Recording works in this copy of Sashwire.app.
enum ScreenRecordingState: Equatable, Sendable {
    // Not granted.
    case missing

    // Granted while this copy runs; it takes effect after a reopen.
    case needsReopen

    // Granted and in effect.
    case ready
}

// Whether something on this Mac accepts SSH connections.
enum RemoteLoginState: Equatable, Sendable {
    // Not checked yet; the step doesn't tick off.
    case unknown

    // Nothing accepted a connection.
    case off

    // Something accepts SSH connections: a connection was accepted.
    case accepting
}

// Whether `sashwire` runs by name: the menu item's Install Command-Line
// Tool… would find it there already.
enum ToolStepState: Equatable, Sendable {
    // /usr/local/bin/sashwire links to this copy, or Homebrew's link is
    // there.
    case installed

    // Anything else: nothing, a link to another copy, or a file Sashwire
    // didn't make.
    case notInstalled

    // This copy can't install it, for the reason given.
    case unavailable(ToolInstallProblem)
}

// Everything the step list depends on.
struct SetupFacts: Equatable, Sendable {
    let screenRecording: ScreenRecordingState
    let accessibility: Permission
    let input: InputSupport

    // Steps the person put off with "Not now" or "Skip".
    let deferred: Set<DeferrableStep>

    let remoteLogin: RemoteLoginState
    let commandLineTool: ToolStepState

    // Permissions whose System Settings page was opened in this run.
    let settingsOpened: Set<PermissionKind>

    let notice: GrantNotice

    let host: HostFacts
}

// Derives the setup page from the facts as they are now, not from saved
// progress.
//
// Rows: Screen Recording and Ready always; Reopen only when a grant
// waits for it; Accessibility only with input and not put off; Remote
// Login and the command-line tool unless skipped. Each satisfied row is
// ✓, the first other one ● (Reopen and Ready are never satisfied, so
// there always is one), the rest ○. Rows are numbered from 1; Reopen
// takes Screen Recording's number and isn't counted, so the count stays
// put while it comes and goes. The panel is the ● row's. The notice
// shows above the rows while `GrantNotice.shown(on:)` keeps it.
enum SetupSteps {
    private static let order: [SetupStep] = [
        .screenRecording, .reopen, .accessibility, .remoteLogin, .commandLineTool, .done,
    ]

    static func page(for facts: SetupFacts) -> SetupPage {
        let shown = order.filter { isShown($0, facts) }
        let current = shown.first { !isSatisfied($0, facts) } ?? .done
        let rows = zip(shown, numbers(of: shown)).map { step, number in
            SetupRow(
                step: step,
                mark: mark(of: step, current: current, facts: facts),
                title: SetupText.title(of: step),
                reason: SetupText.reason(of: step),
                number: number
            )
        }

        // Ready is always the last row, so its number is the count.
        let count = rows.last?.number ?? 0
        let position = rows.first { $0.step == current }?.number ?? count
        let panel = panel(for: current, facts: facts)

        // A notice can first appear on Ready; under a warning there,
        // nothing is celebrated.
        return SetupPage(
            notice: SetupText.notice(for: facts.notice.shown(on: current).kinds),
            subtitle: SetupText.subtitle(step: position, of: count),
            rows: rows,
            panel: panel,
            celebrates: facts.notice.isUnshown && panel.readyMark != .warning
        )
    }

    // Each step's number: Reopen repeats the one before it.
    private static func numbers(of steps: [SetupStep]) -> [Int] {
        var number = 0
        return steps.map { step in
            if step != .reopen {
                number += 1
            }

            return number
        }
    }

    private static func isShown(_ step: SetupStep, _ facts: SetupFacts) -> Bool {
        switch step {
        case .screenRecording, .done:
            true
        case .reopen:
            facts.screenRecording == .needsReopen
        case .accessibility:
            facts.input == .available && !facts.deferred.contains(.accessibility)
        case .remoteLogin:
            !facts.deferred.contains(.remoteLogin)
        case .commandLineTool:
            !facts.deferred.contains(.commandLineTool)
        }
    }

    private static func isSatisfied(_ step: SetupStep, _ facts: SetupFacts) -> Bool {
        switch step {
        case .screenRecording:
            facts.screenRecording != .missing
        case .accessibility:
            facts.accessibility == .granted
        case .remoteLogin:
            facts.remoteLogin == .accepting
        case .commandLineTool:
            facts.commandLineTool == .installed
        case .reopen, .done:
            false
        }
    }

    private static func mark(of step: SetupStep, current: SetupStep, facts: SetupFacts)
        -> StepMark
    {
        if isSatisfied(step, facts) {
            return .done
        }

        return step == current ? .current : .upcoming
    }

    // Putting the step off is a link; of the other buttons, the last is
    // the way forward and the only prominent one. Once System Settings
    // was opened for Screen Recording, that is Reopen.
    private static func panel(for step: SetupStep, facts: SetupFacts) -> SetupPanel {
        let actions = actions(for: step, facts: facts)
        let forward = actions.last { !putsOff($0) }
        return SetupPanel(
            message: message(for: step, facts: facts),
            detail: detail(for: step, facts: facts),
            commands: step == .done
                ? SetupText.connectCommands(facts.host, tool: facts.commandLineTool) : [],
            iconNote: step == .done ? SetupText.iconNote : nil,
            buttons: actions.map { action in
                SetupButton(
                    title: SetupText.label(of: action),
                    action: action,
                    emphasis: emphasis(of: action, forward: forward)
                )
            },
            readyMark: readyMark(for: step, facts: facts)
        )
    }

    private static func emphasis(of action: SetupAction, forward: SetupAction?)
        -> ButtonEmphasis
    {
        if putsOff(action) {
            return .link
        }

        return action == forward ? .prominent : .standard
    }

    private static func putsOff(_ action: SetupAction) -> Bool {
        action == .notNow || action == .skip
    }

    // A copy that can't install the tool says why on the tool's step and
    // on Ready, in the alert's words, instead of their usual message.
    // Ready's large title holds one line, so it takes the alert's title
    // and its detail the body.
    private static func message(for step: SetupStep, facts: SetupFacts) -> String {
        guard step == .commandLineTool || step == .done, let problem = toolProblem(facts) else {
            return SetupText.message(of: step)
        }

        let alert = ToolInstallText.unavailable(problem)
        return step == .done ? alert.title : alert.body
    }

    // Ready introduces its commands, or, for a copy that can't install
    // the tool, says why there are none.
    private static func detail(for step: SetupStep, facts: SetupFacts) -> String? {
        switch step {
        case .screenRecording:
            offersReopen(facts) ? SetupText.reopenDetail : nil
        case .done:
            toolProblem(facts).map { ToolInstallText.unavailable($0).body }
                ?? SetupText.connectDetail
        case .reopen, .accessibility, .remoteLogin, .commandLineTool:
            nil
        }
    }

    // Ready's check, or a warning while this copy can't install the tool;
    // nil on every other step.
    private static func readyMark(for step: SetupStep, facts: SetupFacts) -> ReadyMark? {
        guard step == .done else {
            return nil
        }

        return toolProblem(facts) == nil ? .ready : .warning
    }

    // Why this copy can't install the command-line tool; nil when it can.
    private static func toolProblem(_ facts: SetupFacts) -> ToolInstallProblem? {
        guard case .unavailable(let problem) = facts.commandLineTool else {
            return nil
        }

        return problem
    }

    private static func actions(for step: SetupStep, facts: SetupFacts) -> [SetupAction] {
        switch step {
        case .screenRecording:
            let open = SetupAction.openSettings(.screenRecording)
            return offersReopen(facts) ? [open, .reopen] : [open]
        case .reopen:
            return [.reopen]
        case .accessibility:
            return [.openSettings(.accessibility), .notNow]
        case .remoteLogin:
            return [.openSettings(.sharing), .skip]
        case .commandLineTool:
            // Install… could only fail for a copy that can't install it.
            return toolProblem(facts) == nil ? [.installTool, .skip] : [.skip]
        case .done:
            return [.done]
        }
    }

    // What "Skip" puts off while `step` is current: the command-line
    // tool's step on its own panel; Remote Login, the only other step
    // that offers Skip, on any other.
    static func skipped(on step: SetupStep) -> DeferrableStep {
        step == .commandLineTool ? .commandLineTool : .remoteLogin
    }

    // macOS may report a Screen Recording grant only after a reopen, so
    // once System Settings was opened for it the step offers one.
    private static func offersReopen(_ facts: SetupFacts) -> Bool {
        facts.settingsOpened.contains(.screenRecording)
    }
}

extension PermissionKind {
    // The setup step that turns this permission on.
    var step: SetupStep {
        switch self {
        case .screenRecording:
            .screenRecording
        case .accessibility:
            .accessibility
        }
    }
}
