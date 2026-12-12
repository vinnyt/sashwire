import SashwireCore
import Testing

@testable import SashwireAppCore

private let granted = PermissionSnapshot(screenRecording: .granted, accessibility: .granted)
private let noScreen = PermissionSnapshot(screenRecording: .denied, accessibility: .granted)
private let noAccess = PermissionSnapshot(screenRecording: .granted, accessibility: .denied)

// Nothing put off, no setup under way and no grant awaited, unless the
// test says so.
private func record(
    deferred: Set<DeferrableStep> = [],
    progress: SetupProgress = .idle,
    awaiting: Set<PermissionKind> = []
) -> SetupRecord {
    SetupRecord(deferred: deferred, progress: progress, awaiting: awaiting)
}

@Suite("Setup rules")
struct SetupRulesTests {
    // What a decision sees: the permissions just read, the saved record and
    // the input switch, with the command-line tool installed (its own tests
    // are in SetupStepsTests+Tool.swift). The label names the case in test
    // output.
    struct Situation: Sendable, CustomTestStringConvertible {
        let testDescription: String
        let permissions: PermissionSnapshot
        let record: SetupRecord
        let input: InputSupport

        init(
            _ label: String,
            _ permissions: PermissionSnapshot,
            deferred: Set<DeferrableStep> = [],
            progress: SetupProgress = .idle,
            input: InputSupport = .unavailable
        ) {
            testDescription = label
            self.permissions = permissions
            self.record = SetupRecord(deferred: deferred, progress: progress, awaiting: [])
            self.input = input
        }

        func focus(after trigger: SetupTrigger) -> SetupFocus? {
            SetupRules.focus(
                for: trigger, permissions: permissions, record: record, input: input,
                tool: .installed)
        }
    }

    // MARK: - When the window opens

    @Test(
        "at launch the window comes to the front only while setup has something to ask",
        arguments: [
            (Situation("Screen Recording missing", noScreen), SetupFocus.front),
            (Situation("setup unfinished", granted, progress: .inProgress), .front),
            (Situation("Accessibility missing with input", noAccess, input: .available), .front),
            (Situation("everything granted", granted, input: .available), nil),
            (Situation("Accessibility missing without input", noAccess), nil),
            (
                Situation(
                    "Accessibility put off", noAccess, deferred: [.accessibility], input: .available
                ),
                nil
            ),
        ] as [(Situation, SetupFocus?)]
    )
    func launchFocus(situation: Situation, focus: SetupFocus?) {
        #expect(situation.focus(after: .launch) == focus)
    }

    @Test(
        "the menu opens setup focused, whatever the permissions",
        arguments: [
            Situation("everything granted", granted),
            Situation("Screen Recording missing", noScreen, input: .available),
            Situation("Accessibility put off", noAccess, deferred: [.accessibility]),
        ]
    )
    func menuFocus(situation: Situation) {
        #expect(situation.focus(after: .menu) == .focused)
    }

    // Only the menu takes focus; everything else leaves typing alone.
    // Opening Sashwire again counts too: the CLI's background `open -g`
    // can reopen a running copy as Finder does.
    @Test(
        "a revocation, a refused request, a grant or opening again brings setup to the front",
        arguments: [
            (SetupTrigger.revoked, Situation("Screen Recording revoked", noScreen)),
            (.granted, Situation("everything granted", granted)),
            (.openedAgain, Situation("everything granted", granted)),
            (.openedAgain, Situation("put off", noAccess, deferred: [.accessibility])),
            (.request(.screenRecording), Situation("Screen Recording missing", noScreen)),
            (.request(.accessibility), Situation("with input", noAccess, input: .available)),
        ]
    )
    func otherTriggersFocus(trigger: SetupTrigger, situation: Situation) {
        #expect(situation.focus(after: trigger) == .front)
    }

    // Without input nothing needs Accessibility, so nothing opens for it.
    @Test("without input, a request for Accessibility leaves setup closed")
    func accessibilityRequestNeedsInput() {
        let situation = Situation("without input", noAccess, input: .unavailable)

        #expect(situation.focus(after: .request(.accessibility)) == nil)
    }

    // MARK: - "Not now" and "Skip"

    @Test("opening setup from the menu forgets \"Not now\" and Remote Login's \"Skip\" only")
    func menuClearsChoices() {
        let before = record(
            deferred: [.accessibility, .remoteLogin], progress: .inProgress,
            awaiting: [.screenRecording])

        let after = SetupRules.record(before, after: .menu, input: .available)

        #expect(after == record(progress: .inProgress, awaiting: [.screenRecording]))
    }

    @Test("a request that needs Accessibility forgets \"Not now\" only")
    func accessibilityRequestClearsNotNow() {
        let before = record(deferred: [.accessibility, .remoteLogin], awaiting: [.accessibility])

        let after = SetupRules.record(before, after: .request(.accessibility), input: .available)

        #expect(after == record(deferred: [.remoteLogin], awaiting: [.accessibility]))
    }

    // Without input nothing uses Accessibility, so its "Not now" stands.
    @Test("without input, a request for Accessibility changes nothing")
    func accessibilityRequestWithoutInput() {
        let before = record(deferred: [.accessibility, .remoteLogin])

        let after = SetupRules.record(before, after: .request(.accessibility), input: .unavailable)

        #expect(after == before)
    }

    @Test(
        "every trigger but the menu and an Accessibility request leaves the record alone",
        arguments: [
            SetupTrigger.launch, .openedAgain, .revoked, .granted, .request(.screenRecording),
        ]
    )
    func otherTriggersKeepChoices(trigger: SetupTrigger) {
        let before = record(
            deferred: [.accessibility, .remoteLogin], progress: .inProgress,
            awaiting: [.accessibility])

        #expect(SetupRules.record(before, after: trigger, input: .available) == before)
    }

    // MARK: - Stored form

    // Names a newer or older Sashwire wrote are dropped, not fatal.
    @Test("a stored record keeps the step and permission names it knows")
    func storedForm() {
        let stored = SetupRecord(
            storedDeferred: ["remoteLogin", "bogus"], storedProgress: "inProgress",
            storedAwaiting: ["accessibility", "bogus"])

        #expect(
            stored
                == record(
                    deferred: [.remoteLogin], progress: .inProgress, awaiting: [.accessibility]))
    }

    @Test(
        "a missing or unknown stored progress reads as idle",
        arguments: [nil, "bogus"] as [String?]
    )
    func storedProgressFallback(progress: String?) {
        let stored = SetupRecord(storedDeferred: [], storedProgress: progress, storedAwaiting: [])

        #expect(stored == .fresh)
    }

    @Test("a record survives being stored and read back")
    func storedRoundTrip() {
        let original = record(
            deferred: [.remoteLogin, .accessibility], progress: .inProgress,
            awaiting: [.accessibility, .screenRecording])

        #expect(original.storedDeferred == ["accessibility", "remoteLogin"])
        #expect(original.storedProgress == "inProgress")
        #expect(original.storedAwaiting == ["screenRecording", "accessibility"])
        #expect(
            SetupRecord(
                storedDeferred: original.storedDeferred, storedProgress: original.storedProgress,
                storedAwaiting: original.storedAwaiting)
                == original
        )
    }

    @Test("a fresh record has nothing put off, no setup under way and no grant awaited")
    func freshRecord() {
        #expect(SetupRecord.fresh == record())
    }

    // MARK: - Remote Login probe

    @Test(
        "a connection that completes means Remote Login accepts; one still starting has no answer",
        arguments: [
            (ProbeConnectionState.setup, nil),
            (.preparing, nil),
            (.ready, .accepted),
            (.waiting, .notAccepted),
            (.failed, .notAccepted),
            (.cancelled, .notAccepted),
            (.timedOut, .notAccepted),
        ] as [(ProbeConnectionState, RemoteLoginProbe?)]
    )
    func probeFromConnection(state: ProbeConnectionState, probe: RemoteLoginProbe?) {
        #expect(RemoteLoginProbe(connection: state) == probe)
    }

    @Test(
        "Remote Login counts as on once a probe is accepted, and stays on for this run",
        arguments: [
            (RemoteLoginState.unknown, RemoteLoginProbe.accepted, RemoteLoginState.accepting),
            (.unknown, .notAccepted, .off),
            (.off, .accepted, .accepting),
            (.off, .notAccepted, .off),
            (.accepting, .notAccepted, .accepting),
            (.accepting, .accepted, .accepting),
        ]
    )
    func remoteLoginResult(
        state: RemoteLoginState, probe: RemoteLoginProbe, expected: RemoteLoginState
    ) {
        #expect(SetupRules.remoteLogin(state, after: probe) == expected)
    }

    @Test(
        "Remote Login is probed until it accepts",
        arguments: [(RemoteLoginState.unknown, true), (.off, true), (.accepting, false)]
    )
    func needsProbe(state: RemoteLoginState, expected: Bool) {
        #expect(SetupRules.needsProbe(state, record: .fresh) == expected)
    }

    @Test(
        "a skipped Remote Login is never probed",
        arguments: [RemoteLoginState.unknown, .off]
    )
    func skippedNotProbed(state: RemoteLoginState) {
        #expect(!SetupRules.needsProbe(state, record: record(deferred: [.remoteLogin])))
    }

    // MARK: - Revocation

    @Test(
        "a permission granted before and missing now is revoked",
        arguments: [
            (Situation("Screen Recording", noScreen), PermissionKind.screenRecording),
            (Situation("Accessibility with input", noAccess, input: .available), .accessibility),
        ]
    )
    func revoked(now: Situation, kind: PermissionKind) {
        let revoked = SetupRules.revoked(
            from: granted, to: now.permissions, record: now.record, input: now.input)

        #expect(revoked == kind)
    }

    // An Accessibility that nothing uses, or that was put off, doesn't count.
    @Test(
        "nothing is revoked that was already missing, came back or doesn't count",
        arguments: [
            (noScreen, Situation("still missing", noScreen, input: .available)),
            (noScreen, Situation("granted again", granted, input: .available)),
            (granted, Situation("Accessibility without input", noAccess)),
            (
                granted,
                Situation(
                    "Accessibility put off", noAccess, deferred: [.accessibility], input: .available
                )
            ),
        ]
    )
    func notRevoked(old: PermissionSnapshot, now: Situation) {
        let revoked = SetupRules.revoked(
            from: old, to: now.permissions, record: now.record, input: now.input)

        #expect(revoked == nil)
    }

    // MARK: - Screen Recording and Reopen

    @Test(
        "Screen Recording seen missing once stays missing for the rest of this run",
        arguments: [
            (
                ScreenRecordingHistory.grantedThroughout, Permission.denied,
                ScreenRecordingHistory.missingThisRun
            ),
            (.missingThisRun, .granted, .missingThisRun),
            (.grantedThroughout, .granted, .grantedThroughout),
        ]
    )
    func history(
        before: ScreenRecordingHistory, permission: Permission, after: ScreenRecordingHistory
    ) {
        #expect(SetupRules.history(before, after: permission) == after)
    }

    // A grant made while Sashwire runs takes effect only after a reopen.
    @Test(
        "a grant made during this run needs a reopen; one present throughout is ready",
        arguments: [
            (
                Permission.denied, ScreenRecordingHistory.grantedThroughout,
                ScreenRecordingState.missing
            ),
            (.denied, .missingThisRun, .missing),
            (.granted, .grantedThroughout, .ready),
            (.granted, .missingThisRun, .needsReopen),
        ]
    )
    func screenRecordingState(
        permission: Permission, history: ScreenRecordingHistory, state: ScreenRecordingState
    ) {
        #expect(SetupRules.screenRecording(permission, history: history) == state)
    }
}
