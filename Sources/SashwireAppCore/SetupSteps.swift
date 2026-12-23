import SashwireCore

/// A System Settings page setup opens.
public enum SettingsPane: Equatable, Sendable {
    /// Privacy & Security › Screen & System Audio Recording.
    case screenRecording

    /// Privacy & Security › Accessibility, or, from macOS 27, the page
    /// `ControlPermission.settingsName` names. The address is the same.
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

    /// Control of every app, put off with "Use Chosen Apps": the person
    /// allowed only some, and wants it so.
    case fullAccess

    /// Remote Login, put off with "Skip".
    case remoteLogin

    /// The command-line tool, put off with "Skip".
    case commandLineTool
}

// Derives the setup page from the facts as they are now, not from saved
// progress.
//
// From macOS 27.3 the permission to control apps comes first: with it,
// setup can point at Sashwire on Screen Recording's page.
//
// Rows: Screen Recording and Ready always; Reopen only when a grant
// waits for it; Accessibility only with input and not put off; Remote
// Login and the command-line tool unless skipped. Each satisfied row is
// ✓, the first other one ● (Reopen and Ready are never satisfied, so
// there always is one), the rest ○. Rows are numbered from 1; Reopen
// takes Screen Recording's number and isn't counted, so the count stays
// put while it comes and goes. The panel is the ● row's. The notice
// shows above the rows while `GrantNotice.shown(on:)` keeps it. While the
// notice is held on a step, that row is the ● one, and its panel only says
// that its permission is on.
enum SetupSteps {
    // Reopen follows Screen Recording, whose number it takes.
    private static func order(_ control: ControlPermission) -> [SetupStep] {
        let recording: [SetupStep] = [.screenRecording, .reopen]
        let permissions =
            control.takesDrag ? recording + [.accessibility] : [.accessibility] + recording
        return permissions + [.remoteLogin, .commandLineTool, .done]
    }

    static func page(for facts: SetupFacts) -> SetupPage {
        let shown = order(facts.host.controlPermission).filter { isShown($0, facts) }
        let held = facts.notice.held
        let current = held ?? shown.first { !isSatisfied($0, facts) } ?? .done
        let rows = zip(shown, numbers(of: shown)).map { step, number in
            SetupRow(
                step: step,
                mark: mark(of: step, current: current, facts: facts),
                title: SetupText.title(of: step, control: facts.host.controlPermission),
                reason: SetupText.reason(of: step),
                limit: step == .accessibility ? SetupText.limit(of: facts.reach) : nil,
                number: number
            )
        }

        // Ready is always the last row, so its number is the count.
        let count = rows.last?.number ?? 0
        let position = rows.first { $0.step == current }?.number ?? count
        let panel = held == nil ? panel(for: current, facts: facts) : heldPanel(facts)

        // A notice can first appear on Ready; under a warning there,
        // nothing is celebrated.
        return SetupPage(
            notice: held == nil ? lines(facts.notice.shown(on: current).kinds, facts) : [],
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
            facts.reach.settled(facts.deferred) == .granted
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
        if step == current {
            return .current
        }

        return isSatisfied(step, facts) ? .done : .upcoming
    }

    // The notice's lines for the permissions in `kinds`.
    private static func lines(_ kinds: Set<PermissionKind>, _ facts: SetupFacts) -> [GrantLine] {
        SetupText.notice(
            for: kinds, control: facts.host.controlPermission, reach: facts.reach)
    }

    // The panel of the step the notice is held on: its permission is on,
    // and there is nothing to press.
    private static func heldPanel(_ facts: SetupFacts) -> SetupPanel {
        let kinds = facts.notice.kinds.filter { $0.step == facts.notice.held }
        return SetupPanel(
            message: lines(kinds, facts).map(\.spoken).joined(), detail: nil, caution: nil,
            commands: [], iconNote: nil, buttons: [], readyMark: nil)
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
            caution: SetupText.caution(for: step, control: facts.host.controlPermission),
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
            return step == .accessibility && facts.reach == .chosenApps
                ? SetupText.chosenAppsMessage
                : SetupText.message(of: step, control: facts.host.controlPermission)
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
        case .accessibility:
            facts.reach == .chosenApps ? SetupText.chosenAppsDetail : nil
        case .reopen, .remoteLogin, .commandLineTool:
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
            let open = SetupAction.openSettings(.accessibility)
            return facts.reach == .chosenApps ? [.useChosenApps, open] : [open, .notNow]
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
