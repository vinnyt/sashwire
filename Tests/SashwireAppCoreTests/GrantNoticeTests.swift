import SashwireCore
import Testing

@testable import SashwireAppCore

// The line the setup page shows once a permission the person was sent to
// grant is on, and how long it stays.
@Suite("Grant notice")
struct GrantNoticeTests {
    private static let screenRecordingOn = GrantNotice(kinds: [.screenRecording], step: nil)

    // Screen Recording in effect, the command-line tool installed and
    // nothing put off: Remote Login is current while it is off, Ready once
    // it accepts.
    private static func facts(notice: GrantNotice, remoteLogin: RemoteLoginState) -> SetupFacts {
        SetupFacts(
            screenRecording: .ready,
            reach: .noApps,
            input: .unavailable,
            deferred: [],
            remoteLogin: remoteLogin,
            commandLineTool: .installed,
            settingsOpened: [],
            notice: notice,
            host: AppCoreFixtures.host
        )
    }

    // The awaited grants in effect, with Accessibility read as `accessibility`.
    private static func inEffect(
        _ awaiting: Set<PermissionKind>,
        screenRecording: ScreenRecordingState = .ready,
        accessibility: Permission = .granted,
        input: InputSupport = .available
    ) -> Set<PermissionKind> {
        SetupRules.grantsInEffect(
            awaiting: awaiting, screenRecording: screenRecording, accessibility: accessibility,
            input: input)
    }

    // MARK: - What is announced

    // Sashwire can't show windows until a grant made while it runs takes
    // effect, after a reopen.
    @Test(
        "an awaited Screen Recording is announced once in effect, not while it awaits a reopen",
        arguments: [
            (.ready, [.screenRecording]), (.needsReopen, []), (.missing, []),
        ] as [(ScreenRecordingState, Set<PermissionKind>)]
    )
    func screenRecordingInEffect(state: ScreenRecordingState, expected: Set<PermissionKind>) {
        #expect(Self.inEffect([.screenRecording], screenRecording: state) == expected)
    }

    @Test("an awaited Accessibility is announced once granted")
    func accessibilityInEffect() {
        #expect(Self.inEffect([.accessibility]) == [.accessibility])
    }

    // Without input nothing types or clicks, so the notice would be wrong.
    @Test(
        "an awaited Accessibility is not announced while missing, or without input",
        arguments: [(Permission.denied, InputSupport.available), (.granted, .unavailable)]
    )
    func accessibilityNotInEffect(accessibility: Permission, input: InputSupport) {
        #expect(Self.inEffect([.accessibility], accessibility: accessibility, input: input) == [])
    }

    @Test("only awaited grants are announced, all those in effect")
    func onlyAwaited() {
        #expect(Self.inEffect([]) == [])
        #expect(
            Self.inEffect([.screenRecording, .accessibility]) == [.screenRecording, .accessibility])
    }

    // MARK: - On the page

    @Test("a page with nothing to announce has no notice")
    func noNotice() {
        let page = SetupSteps.page(for: Self.facts(notice: .empty, remoteLogin: .off))

        #expect(page.notice == [])
    }

    @Test("a permission just turned on is announced above the current step")
    func noticeShown() {
        let page = SetupSteps.page(
            for: Self.facts(notice: Self.screenRecordingOn, remoteLogin: .off))

        #expect(page.notice.map(\.headline) == ["Screen Recording is on."])
        #expect(page.current == .remoteLogin)
    }

    @Test("the notice stays while the step it first showed with is current")
    func noticeStaysOnItsStep() {
        let notice = GrantNotice(kinds: [.screenRecording], step: .remoteLogin)

        let page = SetupSteps.page(for: Self.facts(notice: notice, remoteLogin: .off))

        #expect(
            page.notice
                == SetupText.notice(
                    for: [.screenRecording], control: .accessibility, reach: .everyApp))
    }

    @Test("the notice goes once another step is current")
    func noticeGoesWithItsStep() {
        let notice = GrantNotice(kinds: [.screenRecording], step: .remoteLogin)

        let page = SetupSteps.page(for: Self.facts(notice: notice, remoteLogin: .accepting))

        #expect(page.current == .done)
        #expect(page.notice == [])
    }

    @Test(
        "a notice is tied to the step it first shows with, and dropped on another",
        arguments: [
            (
                GrantNotice(kinds: [.accessibility], step: nil), SetupStep.remoteLogin,
                GrantNotice(kinds: [.accessibility], step: .remoteLogin)
            ),
            (
                GrantNotice(kinds: [.accessibility], step: .remoteLogin), .remoteLogin,
                GrantNotice(kinds: [.accessibility], step: .remoteLogin)
            ),
            (GrantNotice(kinds: [.accessibility], step: .remoteLogin), .done, .empty),
            (.empty, .remoteLogin, .empty),
        ]
    )
    func shownOn(notice: GrantNotice, current: SetupStep, after: GrantNotice) {
        #expect(notice.shown(on: current) == after)
    }

    // MARK: - Celebrating

    // The window plays a short burst where a notice first appears, never
    // on a later redraw of it. A notice not yet tied to a step hasn't
    // shown yet.
    @Test(
        "a page celebrates only where its notice first appears",
        arguments: [
            (GrantNotice(kinds: [.screenRecording], step: nil), RemoteLoginState.off, true),
            (GrantNotice(kinds: [.accessibility], step: nil), .accepting, true),
            (GrantNotice(kinds: [.screenRecording], step: .remoteLogin), .off, false),
            (GrantNotice(kinds: [.screenRecording], step: .remoteLogin), .accepting, false),
            (.empty, .off, false),
        ]
    )
    func celebrates(notice: GrantNotice, remoteLogin: RemoteLoginState, expected: Bool) {
        let page = SetupSteps.page(for: Self.facts(notice: notice, remoteLogin: remoteLogin))

        #expect(page.celebrates == expected)
    }
}
