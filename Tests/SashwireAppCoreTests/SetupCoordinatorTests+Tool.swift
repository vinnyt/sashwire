import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

extension SetupCoordinatorTests {
    // The command-line tool's step: when the window opens for it, and its
    // Install… and Skip. It is optional: a missing tool refuses nothing.
    @MainActor
    @Suite("Setup coordinator: command-line tool", .timeLimit(.minutes(1)))
    struct Tool {
        // A rig whose window opened at launch on the tool's step, every
        // step before it done. Its password prompt ends as `install` says.
        private static func openOnTool(install: ToolInstallOutcome = .installed) async -> Rig {
            let rig = Rig(probes: [.accepted], tool: .missing, install: install)
            await rig.coordinator.launched()
            return rig
        }

        // MARK: - Launch

        @Test(
            "a launch opens the window in front, without focus, while the tool isn't installed",
            arguments: [Rig.ToolFiles.missing, .blocked]
        )
        func launchOpensForTool(tool: Rig.ToolFiles) async {
            let rig = Rig(probes: [.accepted], tool: tool)

            await rig.coordinator.launched()

            #expect(rig.focuses == [.front])
            #expect(rig.presentedStep == .commandLineTool)
        }

        @Test(
            "a launch leaves the window closed once the tool is linked here or by Homebrew",
            arguments: [Rig.ToolFiles.linked, .homebrew]
        )
        func launchClosedWhenInstalled(tool: Rig.ToolFiles) async {
            let rig = Rig(tool: tool)

            await rig.coordinator.launched()

            #expect(rig.window.presented == [])
        }

        @Test("a launch leaves the window closed once the tool's step was skipped")
        func launchClosedWhenSkipped() async {
            let record = SetupRecord(deferred: [.commandLineTool], progress: .idle, awaiting: [])
            let rig = Rig(record: record, tool: .missing)

            await rig.coordinator.launched()

            #expect(rig.window.presented == [])
        }

        // MARK: - Skip

        @Test("Skip puts the tool's step off for good: Ready is next, and a launch stays closed")
        func skipHidesForGood() async {
            let rig = await Self.openOnTool()

            rig.window.send(.chose(.skip))
            rig.window.send(.closed)
            await rig.coordinator.launched()

            #expect(rig.memory.saved.last?.deferred == [.commandLineTool])
            #expect(rig.window.presented.map(\.page.current) == [.commandLineTool, .done])
        }

        // Its menu item, Install Command-Line Tool…, stays for later.
        @Test("opening setup from the menu doesn't bring back a skipped tool step")
        func menuKeepsToolSkip() async {
            let record = SetupRecord(
                deferred: [.remoteLogin, .commandLineTool], progress: .idle, awaiting: [])
            let rig = Rig(record: record, tool: .missing)

            await rig.coordinator.openFromMenu()

            let rows = rig.window.presented.last?.page.rows ?? []
            #expect(rig.memory.saved.last?.deferred == [.commandLineTool])
            #expect(!rows.contains { $0.step == .commandLineTool })
        }

        @Test("Skip on Remote Login puts off Remote Login only, and the tool's step is next")
        func skipRemoteLoginKeepsTool() async {
            let rig = Rig(tool: .missing)
            await rig.coordinator.openFromMenu()

            rig.window.send(.chose(.skip))

            #expect(rig.memory.saved.last?.deferred == [.remoteLogin])
            #expect(rig.presentedStep == .commandLineTool)
        }

        // The owner's ruling: closing the window is a way of saying "not
        // now" to an optional step, and setup mustn't reopen for it.
        @Test("closing the window on the tool's step skips it: the next launch stays closed")
        func closingSkipsTool() async {
            let rig = await Self.openOnTool()

            rig.window.send(.closed)
            await rig.coordinator.launched()

            #expect(rig.memory.saved.last?.deferred == [.commandLineTool])
            #expect(rig.memory.saved.last?.progress == .idle)
            #expect(rig.window.presented.count == 1)
        }

        @Test(
            "closing the window on another step only ends setup; the next launch opens it again",
            arguments: [SetupStep.remoteLogin, .accessibility]
        )
        func closingElsewhereSkipsNothing(step: SetupStep) async {
            let input: InputSupport = step == .accessibility ? .available : .unavailable
            let rig = Rig(accessibility: .denied, input: input, tool: .missing)
            await rig.coordinator.launched()
            #expect(rig.presentedStep == step)

            rig.window.send(.closed)
            await rig.coordinator.launched()

            #expect(rig.memory.saved.allSatisfy { $0.deferred.isEmpty })
            #expect(rig.window.presented.map(\.page.current) == [step, step])
        }

        // MARK: - Install

        @Test("Install… runs the installer, reads the link again and ticks the step off")
        func installTicksOff() async {
            let rig = await Self.openOnTool()

            rig.window.send(.chose(.installTool))

            #expect(rig.runner.scripts.count == 1)
            #expect(rig.presenter.shown == [ToolInstallText.installed])
            #expect(rig.presentedStep == .done)
            #expect(rig.focuses == [.front, .front])
        }

        @Test("after an install, Done closes the window and the next launch leaves it closed")
        func installedStaysClosed() async {
            let rig = await Self.openOnTool()

            rig.window.send(.chose(.installTool))
            rig.window.send(.chose(.done))
            await rig.coordinator.launched()

            #expect(rig.window.presented.count == 2)
            #expect(rig.memory.saved.last?.progress == .idle)
        }

        @Test(
            "a cancelled or failed install leaves the tool's step current",
            arguments: [ToolInstallOutcome.cancelled, .failed]
        )
        func unfinishedInstallStays(outcome: ToolInstallOutcome) async {
            let rig = await Self.openOnTool(install: outcome)

            rig.window.send(.chose(.installTool))

            #expect(rig.runner.scripts.count == 1)
            #expect(rig.window.presented.count == 1)
            #expect(rig.presentedStep == .commandLineTool)
            #expect(rig.memory.saved.last?.deferred == [])
        }

        // MARK: - A translocated copy

        // Sashwire opened where it was downloaded: macOS runs it from a
        // temporary copy, which the menu item's installer refuses too.
        private static let translocatedBundle =
            "/private/var/folders/x1/abc123/T/AppTranslocation/"
            + "6A1D9C2E-0F3B-4C5D-8E7F-9A0B1C2D3E4F/d/Sashwire.app"

        @Test("a translocated copy's launch opens on the tool's step, which says to move it")
        func translocatedSaysMove() async {
            let rig = Rig(probes: [.accepted], bundlePath: Self.translocatedBundle, tool: .missing)

            await rig.coordinator.launched()

            let panel = rig.window.presented.last?.page.panel
            #expect(rig.presentedStep == .commandLineTool)
            #expect(panel?.message == ToolInstallText.unavailable(.needsMove).body)
            #expect(panel?.buttons.map(\.action) == [.skip])
        }

        @Test("after Skip on a translocated copy, Ready says to move it and names no path")
        func translocatedReadyAfterSkip() async {
            let rig = Rig(probes: [.accepted], bundlePath: Self.translocatedBundle, tool: .missing)
            await rig.coordinator.launched()

            rig.window.send(.chose(.skip))

            let panel = rig.window.presented.last?.page.panel
            #expect(rig.presentedStep == .done)
            #expect(panel?.message == ToolInstallText.unavailable(.needsMove).title)
            #expect(panel?.detail == ToolInstallText.unavailable(.needsMove).body)
            #expect(panel?.readyMark == .warning)
            #expect(panel?.commands == [])
            #expect(rig.runner.scripts.isEmpty)
        }

        @Test("a tool linked another way, such as from the menu, ticks off on the next poll")
        func linkedElsewhereTicksOff() async throws {
            let rig = await Self.openOnTool()
            // Without an open window there is no poll to wait for.
            try #require(rig.presentedStep == .commandLineTool)
            rig.toolFiles.set(.link(pointingTo: rig.toolHelper), at: ToolInstallPaths.link)

            rig.sleeper.advance()
            await rig.sleeper.waitForPark()

            #expect(rig.presentedStep == .done)
        }

        // MARK: - Requests

        @Test(
            "the tool's step never blocks requests: with it current, sessions find setup finished")
        func toolNeverBlocksRequests() async {
            let rig = await Self.openOnTool()
            let log = RecordingLog()
            let state = SessionState(
                connection: FakeConnection([]), registry: ShareRegistry { _ in }, log: log)
            let gate = SetupGate(permissions: rig.permissions, state: state, log: log)

            #expect(rig.presentedStep == .commandLineTool)
            #expect(gate.isFinished)
            #expect(throws: Never.self) {
                try gate.require()
            }
        }
    }
}
