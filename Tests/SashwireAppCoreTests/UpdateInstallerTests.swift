import SashwireTestSupport
import Testing

@testable import SashwireAppCore

// Sparkle's install and relaunch blocks, held until no CLI is connected,
// with the server stopped first, against the real `UpdateGate`. Events:
// "stop" when the server starts stopping, "stopped" once it has, and a
// block's own name when Sparkle's work would run.
@MainActor
private final class InstallerRig {
    let gate = UpdateGate()
    let events = WaitableList<String>()
    let stopping: Gate
    let relauncher: FakeRelauncher
    let installer: UpdateInstaller

    // `stop` holds the server's stop until released; `relaunch` says
    // whether the reopen command starts.
    init(
        stop: Gate.Mode = .open,
        relaunch: FakeRelauncher.Mode = .succeeds,
        bundlePath: String = AppCoreFixtures.host.bundlePath
    ) {
        let events = events
        let stopping = Gate(stop)
        self.stopping = stopping
        relauncher = FakeRelauncher(relaunch)
        let host = HostFacts(
            userName: "v", localHostName: nil, homeDirectory: "/Users/v",
            bundlePath: bundlePath, processID: AppCoreFixtures.host.processID,
            controlPermission: .accessibility)
        installer = UpdateInstaller(gate: gate, relauncher: relauncher, host: host) {
            events.append("stop")
            await stopping.pass()
            events.append("stopped")
        }
    }

    // A block that records `name` when Sparkle's work would run.
    func block(_ name: String) -> () -> Void {
        { [events] in events.append(name) }
    }

    // Lets the main actor run the jobs already queued on it, such as a
    // task the gate's action started; it runs them in order.
    func settle() async {
        await Task.yield()
    }

    // The command that reopens the fixture's Sashwire.app.
    func reopenCommand() throws -> [String] {
        try #require(
            RelaunchPlan.command(
                processID: AppCoreFixtures.host.processID,
                bundlePath: AppCoreFixtures.host.bundlePath))
    }
}

@MainActor
@Suite("Update installer")
struct UpdateInstallerTests {
    @Test("with no CLI connected, an install stops the server, then runs")
    func idleInstallRuns() async {
        let rig = InstallerRig()

        rig.installer.installWhenIdle(rig.block("install"))

        await rig.events.wait(forCount: 3)
        #expect(rig.events.elements == ["stop", "stopped", "install"])
    }

    @Test(
        "a relaunch is postponed while a CLI is connected, then runs after the server has stopped"
    )
    func busyRelaunchWaits() async {
        let rig = InstallerRig()
        rig.gate.sessionsChanged(to: 1)

        let postponed = rig.installer.shouldPostpone(rig.block("relaunch"))
        rig.gate.sessionsChanged(to: 2)
        rig.gate.sessionsChanged(to: 1)

        #expect(postponed)
        #expect(rig.events.elements.isEmpty)
        rig.gate.sessionsChanged(to: 0)
        await rig.events.wait(forCount: 3)
        #expect(rig.events.elements == ["stop", "stopped", "relaunch"])
    }

    @Test("a waiting install runs once: a later count of zero runs nothing")
    func installRunsOnce() async {
        let rig = InstallerRig()
        rig.gate.sessionsChanged(to: 1)
        rig.installer.installWhenIdle(rig.block("install"))

        rig.gate.sessionsChanged(to: 0)
        await rig.events.wait(forCount: 3)
        rig.gate.sessionsChanged(to: 1)
        rig.gate.sessionsChanged(to: 0)
        await rig.settle()

        #expect(rig.events.elements == ["stop", "stopped", "install"])
    }

    @Test("with no CLI connected, a relaunch goes ahead and nothing is kept")
    func idleRelaunchGoesAhead() async {
        let rig = InstallerRig()

        let postponed = rig.installer.shouldPostpone(rig.block("relaunch"))
        rig.gate.sessionsChanged(to: 1)
        rig.gate.sessionsChanged(to: 0)
        await rig.settle()

        #expect(!postponed)
        #expect(rig.events.elements.isEmpty)
    }

    // The count reached zero, but a CLI connected before the queued task
    // ran, as when the main thread is held by the tool install's admin
    // prompt: the install waits again rather than act on the old count.
    @Test("a CLI connecting before a ready install runs makes it wait again")
    func connectBeforeRunWaitsAgain() async {
        let rig = InstallerRig()
        rig.gate.sessionsChanged(to: 1)
        rig.installer.installWhenIdle(rig.block("install"))

        rig.gate.sessionsChanged(to: 0)
        rig.gate.sessionsChanged(to: 1)
        await rig.settle()
        let whileConnected = rig.events.elements
        rig.gate.sessionsChanged(to: 0)
        await rig.events.wait(forCount: 3)

        #expect(whileConnected.isEmpty)
        #expect(rig.events.elements == ["stop", "stopped", "install"])
    }

    @Test("the newest block replaces a waiting one")
    func newestBlockWins() async {
        let rig = InstallerRig()
        rig.gate.sessionsChanged(to: 1)

        rig.installer.installWhenIdle(rig.block("install"))
        let postponed = rig.installer.shouldPostpone(rig.block("relaunch"))
        rig.gate.sessionsChanged(to: 0)
        await rig.events.wait(forCount: 3)
        await rig.settle()

        #expect(postponed)
        #expect(rig.events.elements == ["stop", "stopped", "relaunch"])
    }

    // Everyone was ended when the server stopped; waiting again would
    // wait with the server down.
    @Test("once the server has stopped, a relaunch isn't postponed")
    func noPostponeAfterStop() async {
        let rig = InstallerRig()
        rig.installer.installWhenIdle(rig.block("install"))
        await rig.events.wait(forCount: 3)

        rig.gate.sessionsChanged(to: 1)
        let postponed = rig.installer.shouldPostpone(rig.block("relaunch"))
        rig.gate.sessionsChanged(to: 0)
        await rig.settle()

        #expect(!postponed)
        #expect(rig.events.elements == ["stop", "stopped", "install"])
    }

    // Left running with its server stopped, Sashwire would serve no one.
    @Test("an update that fails after the server stopped reopens Sashwire, once")
    func failureAfterStopReopens() async throws {
        let rig = InstallerRig()
        rig.installer.installWhenIdle(rig.block("install"))
        await rig.events.wait(forCount: 3)

        rig.installer.updateAborted()
        rig.installer.updateAborted()

        #expect(rig.relauncher.spawned == [try rig.reopenCommand()])
        #expect(rig.relauncher.quitCount == 1)
    }

    @Test("an update that fails while the server stops reopens Sashwire, and its block never runs")
    func failureWhileStoppingReopens() async throws {
        let rig = InstallerRig(stop: .held)
        rig.installer.installWhenIdle(rig.block("install"))
        await rig.stopping.waitForArrivals(1)

        rig.installer.updateAborted()
        rig.stopping.release()
        await rig.events.wait(forCount: 2)

        #expect(rig.relauncher.spawned == [try rig.reopenCommand()])
        #expect(rig.relauncher.quitCount == 1)
        #expect(rig.events.elements == ["stop", "stopped"])
    }

    // An abort also ends a check that found no update. The waiting block
    // belonged to the failed update (Sparkle runs one at a time), so the
    // server isn't stopped for it.
    @Test("an update that fails before the server stops drops its block and reopens nothing")
    func failureBeforeStopDropsBlock() async {
        let rig = InstallerRig()
        rig.gate.sessionsChanged(to: 1)
        rig.installer.installWhenIdle(rig.block("install"))

        rig.installer.updateAborted()
        rig.gate.sessionsChanged(to: 0)
        await rig.settle()

        #expect(rig.events.elements.isEmpty)
        #expect(rig.relauncher.spawned.isEmpty)
        #expect(rig.relauncher.quitCount == 0)
    }

    // The next CLI starts Sashwire when it isn't running.
    @Test("reopening still quits when the reopen command can't start")
    func reopenQuitsWhenSpawnFails() async throws {
        let rig = InstallerRig(relaunch: .fails)
        rig.installer.installWhenIdle(rig.block("install"))
        await rig.events.wait(forCount: 3)

        rig.installer.updateAborted()

        #expect(rig.relauncher.spawned == [try rig.reopenCommand()])
        #expect(rig.relauncher.quitCount == 1)
    }

    @Test("outside an app bundle, reopening only quits")
    func reopenOutsideBundleQuits() async {
        let rig = InstallerRig(bundlePath: "/Users/v/sashwire/.build/debug/SashwireApp")
        rig.installer.installWhenIdle(rig.block("install"))
        await rig.events.wait(forCount: 3)

        rig.installer.updateAborted()

        #expect(rig.relauncher.spawned.isEmpty)
        #expect(rig.relauncher.quitCount == 1)
    }
}
