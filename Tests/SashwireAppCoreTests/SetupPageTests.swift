import SashwireCore
import Testing

@testable import SashwireAppCore

// What the window draws for each row and the header: numbers, symbols,
// captions and the step count.
@Suite("Setup page")
struct SetupPageTests {
    // Nothing granted, nothing put off, Remote Login off, the command-line
    // tool not installed, nothing to announce, unless the test says
    // otherwise.
    private static func facts(
        screenRecording: ScreenRecordingState = .missing,
        input: InputSupport = .unavailable,
        deferred: Set<DeferrableStep> = [],
        remoteLogin: RemoteLoginState = .off,
        commandLineTool: ToolStepState = .notInstalled
    ) -> SetupFacts {
        SetupFacts(
            screenRecording: screenRecording,
            accessibility: .denied,
            input: input,
            deferred: deferred,
            remoteLogin: remoteLogin,
            commandLineTool: commandLineTool,
            settingsOpened: [],
            notice: .empty,
            host: AppCoreFixtures.host
        )
    }

    // Screen Recording done, Accessibility current, then Remote Login, the
    // command-line tool and Ready to do.
    private static let fiveRows = facts(screenRecording: .ready, input: .available)

    // MARK: - Numbers and count

    // Reopen Sashwire finishes Screen Recording: it takes that step's
    // number and isn't counted, so the count doesn't jump while it shows.
    @Test(
        "rows are numbered from 1, Reopen sharing Screen Recording's number",
        arguments: [
            (Self.facts(), [1, 2, 3, 4]),
            (Self.facts(screenRecording: .needsReopen), [1, 1, 2, 3, 4]),
            (Self.fiveRows, [1, 2, 3, 4, 5]),
        ]
    )
    func rowNumbers(facts: SetupFacts, numbers: [Int]) {
        #expect(SetupSteps.page(for: facts).rows.map(\.number) == numbers)
    }

    @Test(
        "the subtitle counts the steps and names the current one; Reopen isn't counted",
        arguments: [
            (Self.facts(), "4 quick steps · Step 1 of 4"),
            (Self.facts(screenRecording: .needsReopen), "4 quick steps · Step 1 of 4"),
            (Self.facts(remoteLogin: .accepting), "4 quick steps · Step 1 of 4"),
            (Self.facts(screenRecording: .ready), "4 quick steps · Step 2 of 4"),
            (
                Self.facts(screenRecording: .ready, remoteLogin: .accepting),
                "4 quick steps · Step 3 of 4"
            ),
            (
                Self.facts(
                    screenRecording: .ready, remoteLogin: .accepting, commandLineTool: .installed),
                "4 quick steps · Step 4 of 4"
            ),
            (Self.fiveRows, "5 quick steps · Step 2 of 5"),
            (Self.facts(deferred: [.remoteLogin]), "3 quick steps · Step 1 of 3"),
            (
                Self.facts(deferred: [.remoteLogin, .commandLineTool]),
                "2 quick steps · Step 1 of 2"
            ),
        ]
    )
    func subtitle(facts: SetupFacts, subtitle: String) {
        #expect(SetupSteps.page(for: facts).subtitle == subtitle)
    }

    // MARK: - Rows

    @Test("a done row shows a check; the current one its number filled, those to do outlined")
    func rowSymbols() {
        let page = SetupSteps.page(for: Self.fiveRows)

        #expect(
            page.rows.map(\.symbolName) == [
                "checkmark.circle.fill", "2.circle.fill", "3.circle", "4.circle", "5.circle",
            ]
        )
    }

    // A done row collapses to its name; the current one's card shows its
    // message instead.
    @Test("only rows still to do show their reason after their name, and Ready has none")
    func rowCaptions() {
        let page = SetupSteps.page(for: Self.fiveRows)

        #expect(
            page.rows.map(\.caption) == [
                nil, nil, "to connect over SSH", "to run sashwire over SSH", nil,
            ]
        )
    }

    // MARK: - Commands

    @Test(
        "steps before Ready have no commands to copy",
        arguments: [
            Self.facts(), Self.facts(screenRecording: .needsReopen),
            Self.facts(screenRecording: .ready),
            Self.facts(screenRecording: .ready, remoteLogin: .accepting),
        ]
    )
    func noCommandsBeforeReady(facts: SetupFacts) {
        #expect(SetupSteps.page(for: facts).panel.commands == [])
    }
}
