import SashwireCore
import Testing

@testable import SashwireAppCore

extension SetupStepsTests {
    // From macOS 27.3 the person can let Sashwire control only the apps
    // they choose. Setup says what that leaves out, and takes it if they
    // want it so.
    @Suite("Setup steps: chosen apps")
    struct ChosenApps {
        // Screen Recording in effect; control of `reach`, with `deferred`
        // put off.
        private static func page(
            _ reach: ControlReach, deferred: Set<DeferrableStep> = [], notice: GrantNotice = .empty
        ) -> SetupPage {
            let host = AppCoreFixtures.host
            return SetupSteps.page(
                for: SetupFacts(
                    screenRecording: .ready, reach: reach, input: .available, deferred: deferred,
                    remoteLogin: .off, commandLineTool: .notInstalled,
                    settingsOpened: [.accessibility], notice: notice,
                    host: HostFacts(
                        userName: host.userName, localHostName: host.localHostName,
                        homeDirectory: host.homeDirectory, bundlePath: host.bundlePath,
                        processID: host.processID, controlPermission: .protectionOverride)))
        }

        @Test("with chosen apps the step stays, says what's missing and offers both ways on")
        func offersBoth() {
            let page = Self.page(.chosenApps)

            #expect(page.current == .accessibility)
            #expect(
                page.panel.message
                    == "Sashwire can control only the apps you chose. Other apps, and every Open "
                    + "and Save panel, will be view-only.")
            #expect(
                page.panel.detail
                    == "To add an app, click ⓘ beside Sashwire in System Settings and set the app "
                    + "to Always. For everything, give it full access there.")
            #expect(
                page.panel.buttons == [
                    SetupButton(
                        title: "Use Chosen Apps", action: .useChosenApps, emphasis: .standard),
                    SetupButton(
                        title: "Open System Settings", action: .openSettings(.accessibility),
                        emphasis: .prominent),
                ])
        }

        @Test("once the person settles for them, the step is done and says so")
        func settled() {
            let page = Self.page(.chosenApps, deferred: [.fullAccess])
            let row = page.rows.first { $0.step == .accessibility }

            #expect(page.current == .remoteLogin)
            #expect(row?.mark == .done)
            #expect(row?.caption == "chosen apps only")
            #expect(
                row.map(SetupText.spokenRow)
                    == "Done: System & App Protection Override, chosen apps only")
        }

        @Test(
            "with full access the step is done, with nothing to add",
            arguments: [Set<DeferrableStep>(), [.fullAccess]])
        func fullAccess(deferred: Set<DeferrableStep>) {
            let row = Self.page(.everyApp, deferred: deferred).rows
                .first { $0.step == .accessibility }

            #expect(row?.mark == .done)
            #expect(row?.caption == nil)
        }

        @Test("with no app allowed the step asks as at first, whatever was settled")
        func noApps() {
            let page = Self.page(.noApps, deferred: [.fullAccess])

            #expect(page.current == .accessibility)
            #expect(
                page.panel.buttons.map(\.action) == [.openSettings(.accessibility), .notNow])
        }

        @Test("the notice says which apps Sashwire can type into")
        func notice() {
            let granted = GrantNotice(kinds: [.accessibility], step: nil)
            let chosen = Self.page(.chosenApps, deferred: [.fullAccess], notice: granted)
            let every = Self.page(.everyApp, notice: granted)

            #expect(
                chosen.notice.map(\.detail)
                    == ["Sashwire can now type and click in the apps you chose."])
            #expect(every.notice.map(\.detail) == ["Sashwire can now type and click for you."])
        }
    }
}
