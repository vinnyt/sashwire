import SashwireCore
import Testing

@testable import SashwireAppCore

extension SetupStepsTests {
    // The permission to control apps, as each macOS names it.
    @Suite("Setup steps: the permission to control apps")
    struct Control {
        // Screen Recording, in effect unless given, and Accessibility, off
        // unless given, on this Mac.
        private static func facts(
            _ control: ControlPermission, screenRecording: ScreenRecordingState = .ready,
            accessibility: Permission = .denied,
            notice: GrantNotice = .empty
        ) -> SetupFacts {
            let host = AppCoreFixtures.host
            return SetupFacts(
                screenRecording: screenRecording,
                reach: ControlReach(accessibility),
                input: .available,
                deferred: [],
                remoteLogin: .off,
                commandLineTool: .notInstalled,
                settingsOpened: [],
                notice: notice,
                host: HostFacts(
                    userName: host.userName, localHostName: host.localHostName,
                    homeDirectory: host.homeDirectory, bundlePath: host.bundlePath,
                    processID: host.processID, controlPermission: control)
            )
        }

        @Test(
            "the step has the name and message of this Mac's macOS",
            arguments: [
                ControlPermission.accessibility, .deviceControl, .protectionOverride,
            ]
        )
        func step(control: ControlPermission) {
            let page = SetupSteps.page(for: Self.facts(control))

            let row = page.rows.first { $0.step == .accessibility }
            #expect(row?.title == control.settingsName)
            #expect(
                page.panel.message == SetupText.message(of: .accessibility, control: control))
        }

        // With control, setup can point at Sashwire's row on Screen
        // Recording's page.
        @Test("from macOS 27.3 control comes first, then Screen Recording and its reopen")
        func controlFirst() {
            let page = SetupSteps.page(for: Self.facts(.protectionOverride))

            #expect(
                page.rows.map(\.step) == [
                    .accessibility, .screenRecording, .remoteLogin, .commandLineTool, .done,
                ])
            #expect(page.current == .accessibility)
            #expect(page.subtitle == "5 quick steps · Step 1 of 5")

            let reopen = SetupSteps.page(
                for: Self.facts(
                    .protectionOverride, screenRecording: .needsReopen, accessibility: .granted))
            #expect(
                reopen.rows.prefix(3).map(\.step) == [.accessibility, .screenRecording, .reopen])
            #expect(reopen.rows.prefix(4).map(\.number) == [1, 2, 2, 3])
            #expect(reopen.current == .reopen)
        }

        @Test(
            "before macOS 27.3 Screen Recording comes first",
            arguments: [ControlPermission.accessibility, .deviceControl])
        func screenRecordingFirst(control: ControlPermission) {
            let page = SetupSteps.page(for: Self.facts(control))

            #expect(page.rows.prefix(2).map(\.step) == [.screenRecording, .accessibility])
        }

        // From macOS 27.3 full access also covers the person's data, which
        // Sashwire doesn't need; the step says so.
        @Test(
            "the step warns what the permission covers and lets others do",
            arguments: [
                (
                    ControlPermission.accessibility,
                    "Sashwire acts only on windows you show, but that limit is its own: macOS "
                        + "can't enforce it. "
                ),
                (
                    .deviceControl,
                    "Sashwire acts only on windows you show, but that limit is its own: macOS "
                        + "can't enforce it. "
                ),
                (
                    .protectionOverride,
                    "Full access also covers your messages, mail, photos and browsing, which "
                        + "Sashwire doesn't need. It acts only on windows you show, but macOS "
                        + "can't enforce that. "
                ),
            ]
        )
        func caution(control: ControlPermission, covers: String) {
            let page = SetupSteps.page(for: Self.facts(control))
            let caution = page.panel.caution

            #expect(page.current == .accessibility)
            #expect(caution?.headline == "This is a powerful permission")
            #expect(
                caution?.detail
                    == covers + "Anyone who can sign in to this Mac over SSH as you will be able "
                    + "to see and control its windows. You can turn it off at any time in System "
                    + "Settings.")
            #expect(
                caution?.spoken
                    == "This is a powerful permission. " + (caution?.detail ?? ""))
        }

        @Test("no other step warns")
        func noOtherCaution() {
            let screen = SetupSteps.page(
                for: Self.facts(
                    .protectionOverride, screenRecording: .missing, accessibility: .granted))
            let login = SetupSteps.page(
                for: Self.facts(.protectionOverride, accessibility: .granted))

            #expect(screen.current == .screenRecording)
            #expect(screen.panel.caution == nil)
            #expect(login.current == .remoteLogin)
            #expect(login.panel.caution == nil)
        }

        @Test("once granted, it is announced by the name of this Mac's macOS")
        func announced() {
            let page = SetupSteps.page(
                for: Self.facts(
                    .protectionOverride, accessibility: .granted,
                    notice: GrantNotice(kinds: [.accessibility], step: nil)))

            #expect(page.notice.map(\.headline) == ["System & App Protection Override is on."])
        }
    }
}
