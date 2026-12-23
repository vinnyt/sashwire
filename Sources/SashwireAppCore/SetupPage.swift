/// A step of the setup window. `SetupSteps` orders them.
public enum SetupStep: Equatable, Sendable {
    /// Turn on Screen Recording.
    case screenRecording

    /// Reopen Sashwire, so a Screen Recording grant made while it runs
    /// takes effect.
    case reopen

    /// Turn on Accessibility. Shown only once Sashwire has input.
    case accessibility

    /// Turn on Remote Login, so the Mac accepts SSH connections.
    case remoteLogin

    /// Install the command-line tool, so `sashwire` runs by name over SSH.
    /// Optional, like Remote Login.
    case commandLineTool

    /// Ready: how to connect.
    case done
}

/// The mark before a step's row.
public enum StepMark: String, Equatable, Sendable {
    /// The step is satisfied.
    case done = "✓"

    /// The first step not yet satisfied: the panel below is for it.
    case current = "●"

    /// A step not yet satisfied, after the current one.
    case upcoming = "○"
}

/// One row of the step list: its mark, number, the step's name and why
/// Sashwire needs it.
public struct SetupRow: Equatable, Sendable {
    // SF Symbols: a check in a filled circle, and the suffixes after a
    // number for one in a filled or an outlined circle.
    private static let doneSymbol = "checkmark.circle.fill"
    private static let filledCircle = ".circle.fill"
    private static let outlinedCircle = ".circle"

    /// The row's step.
    public let step: SetupStep

    /// Its mark.
    public let mark: StepMark

    /// Its name, such as "Screen Recording".
    public let title: String

    /// Why Sashwire needs it, such as "to show your windows"; empty for
    /// Ready.
    public let reason: String

    /// What the step was granted for, when that isn't everything, such as
    /// "chosen apps only"; nil otherwise.
    public let limit: String?

    /// Its number, from 1. Reopen Sashwire finishes Screen Recording, so
    /// it takes that step's number.
    public let number: Int

    /// The SF Symbol before its name: a check once done, its number in a
    /// filled circle while current, in an outlined one while to do.
    public var symbolName: String {
        switch mark {
        case .done:
            Self.doneSymbol
        case .current:
            "\(number)" + Self.filledCircle
        case .upcoming:
            "\(number)" + Self.outlinedCircle
        }
    }

    /// What the row shows after its name: its reason while it is to do,
    /// and its limit, if any, once done. Nil while current (its card shows
    /// the message instead), and for Ready, which has no reason.
    public var caption: String? {
        switch mark {
        case .done:
            limit
        case .current:
            nil
        case .upcoming:
            reason.isEmpty ? nil : reason
        }
    }
}

/// What a setup button does.
public enum SetupAction: Equatable, Sendable {
    /// Opens a System Settings page. From macOS 27.3, Screen Recording is
    /// asked for first.
    case openSettings(SettingsPane)

    /// Quits Sashwire and opens it again.
    case reopen

    /// Puts the Accessibility step off.
    case notNow

    /// Goes on with control of only the apps the person chose.
    case useChosenApps

    /// Puts the current step off: Remote Login or the command-line tool.
    case skip

    /// Installs the command-line tool as Install Command-Line Tool… does:
    /// behind one password prompt, then saying how it went.
    case installTool

    /// Closes the window once setup is done.
    case done
}

/// How a button stands out under its step.
public enum ButtonEmphasis: Equatable, Sendable {
    /// Filled in Sashwire's accent colour: the step's way forward. Each
    /// step has one.
    case prominent

    /// An ordinary button beside the prominent one.
    case standard

    /// A link: it puts the step off.
    case link
}

/// A button under the current step.
public struct SetupButton: Equatable, Sendable {
    /// The button's label.
    public let title: String

    /// What it does.
    public let action: SetupAction

    /// How it stands out.
    public let emphasis: ButtonEmphasis
}

/// Ready's large mark, above its message.
public enum ReadyMark: Equatable, Sendable {
    /// A check: Sashwire is ready to connect to.
    case ready

    /// A warning sign: this copy can't install the command-line tool, so
    /// it isn't ready to use over SSH.
    case warning
}

/// What to know before a step, shown with a warning sign.
public struct SetupCaution: Equatable, Sendable {
    private static let sentenceGap = ". "

    /// The warning in a few words.
    public let headline: String

    /// What the step lets others do, and how to undo it.
    public let detail: String

    /// Both, as VoiceOver reads them.
    public var spoken: String {
        headline + Self.sentenceGap + detail
    }
}

/// The current step's text and buttons.
public struct SetupPanel: Equatable, Sendable {
    /// What the step asks for, and why.
    public let message: String

    /// More text under the message, if any: the Reopen hint, or, once
    /// setup is done, the line above the commands.
    public let detail: String?

    /// What to know before the step, if anything.
    public let caution: SetupCaution?

    /// Commands to copy, each whole: on Ready, how to connect; empty on
    /// every other step.
    public let commands: [String]

    /// On Ready, where Sashwire's menu bar icon is and how to make it
    /// visible; nil on every other step.
    public let iconNote: String?

    /// The step's buttons, in order.
    public let buttons: [SetupButton]

    /// Ready's large mark; nil on every other step, whose card shows its
    /// row's mark instead.
    public let readyMark: ReadyMark?
}

/// One permission just turned on, as the notice above the steps
/// announces it: what came on, then what that allows.
public struct GrantLine: Equatable, Sendable {
    private static let sentenceGap = " "

    /// What came on, such as "Screen Recording is on."
    public let headline: String

    /// What that allows, such as "Sashwire can now show your windows."
    public let detail: String

    /// Both sentences, as VoiceOver reads them.
    public var spoken: String {
        headline + Self.sentenceGap + detail
    }
}

/// What the setup window shows: a notice of permissions just turned on,
/// the step list and the current step's panel.
public struct SetupPage: Equatable, Sendable {
    /// One line per permission the person was sent to grant that is now
    /// on, shown above the rows; empty when there is nothing to announce.
    public let notice: [GrantLine]

    /// The line under the window's title: how many steps there are and
    /// which one is current, such as "3 quick steps · Step 1 of 3".
    public let subtitle: String

    /// The steps, in order.
    public let rows: [SetupRow]

    /// The current step's panel.
    public let panel: SetupPanel

    /// Whether the window plays a short burst as it shows this page: true
    /// only on the page where the notice first appears, false on later
    /// redraws of it.
    public let celebrates: Bool

    /// The step marked ●, or `.done` when none is.
    public var current: SetupStep {
        rows.first { $0.mark == .current }?.step ?? .done
    }

    // The page as it stays on screen once its burst played.
    var settled: SetupPage {
        SetupPage(
            notice: notice, subtitle: subtitle, rows: rows, panel: panel, celebrates: false)
    }
}
