/// Decides when Sparkle may install a downloaded update and relaunch the
/// app: only while no CLI is connected (`UpdateGate`), and only after
/// `beforeRelaunch` has stopped the server, so a CLI connecting in the gap
/// is ended cleanly rather than cut off mid-frame.
///
///     Sparkle's block ─▶ kept (the newest wins) ─▶ gate: no CLI connected
///         ─▶ beforeRelaunch() ─▶ the block, once
///
/// If the update fails once the server is stopping, nothing would serve
/// CLIs any more, so Sashwire reopens: a fresh copy serves again. The
/// blocks are Sparkle's; its adapter forwards its delegate calls here, on
/// the main actor, where Sparkle wants its blocks run.
@MainActor
public final class UpdateInstaller {
    private let gate: UpdateGate
    private let relauncher: any AppRelaunching
    private let host: HostFacts
    private let beforeRelaunch: @MainActor () async -> Void

    // The block waiting for the gate. Like the gate, only the newest.
    private var waiting: (() -> Void)?

    // Set once `beforeRelaunch` has begun: the server is stopping or
    // stopped, and every CLI was ended.
    private var serverStopped = false

    // Set once a failed update has asked Sashwire to reopen.
    private var reopening = false

    /// An installer that holds Sparkle's blocks on `gate` and runs
    /// `beforeRelaunch` before any of them. After a failed update it
    /// reopens Sashwire, at `host`'s bundle path, with `relauncher`.
    public init(
        gate: UpdateGate,
        relauncher: any AppRelaunching,
        host: HostFacts,
        beforeRelaunch: @escaping @MainActor () async -> Void
    ) {
        self.gate = gate
        self.relauncher = relauncher
        self.host = host
        self.beforeRelaunch = beforeRelaunch
    }

    /// Runs `install` once no CLI is connected (at once if none is), after
    /// `beforeRelaunch`: for an update Sparkle downloaded and would
    /// otherwise install on quit. `install` installs it and relaunches.
    public func installWhenIdle(_ install: @escaping () -> Void) {
        keep(install)
    }

    /// Whether Sparkle should hold off relaunching for an update. True
    /// while a CLI is connected: `relaunch` then runs, after
    /// `beforeRelaunch`, once none is. False when none is connected, and
    /// once `beforeRelaunch` has begun, since every CLI was ended then.
    public func shouldPostpone(_ relaunch: @escaping () -> Void) -> Bool {
        guard !serverStopped, !gate.isIdle() else {
            return false
        }

        keep(relaunch)
        return true
    }

    /// Sparkle's update ended with an error (as a check that finds nothing
    /// also does). The waiting block, which belonged to it, never runs:
    /// Sparkle runs one update at a time. Before `beforeRelaunch` has
    /// begun, that is all. After, Sashwire reopens, once.
    public func updateAborted() {
        waiting = nil
        guard serverStopped, !reopening else {
            return
        }

        reopening = true
        reopen()
    }

    // Keeps `block` and asks the gate for an install. The gate may run its
    // action inside `SessionActivity`'s lock, on a session's thread, so the
    // action only starts a task; the block runs on the main actor.
    private func keep(_ block: @escaping () -> Void) {
        waiting = block
        _ = gate.install { [weak self] in
            Task { @MainActor in await self?.runWaiting() }
        }
    }

    // Stops the server, then runs the waiting block, at most once. With no
    // block waiting, as after a failed update, the server keeps serving.
    // A CLI may have connected since the gate saw zero, while this task
    // was queued (the main thread can be held, as by the tool install's
    // admin prompt): then the block goes back to the gate to wait again.
    private func runWaiting() async {
        guard let block = waiting else {
            return
        }

        guard gate.isIdle() else {
            keep(block)
            return
        }

        serverStopped = true
        await beforeRelaunch()
        guard let block = waiting else {
            return
        }

        waiting = nil
        block()
    }

    // Starts the command that opens Sashwire again once this copy has
    // exited, then quits. It quits even when the command can't start (the
    // relauncher logs why) or Sashwire isn't in an app bundle: a copy with
    // no server only gets in the way, and the next CLI starts Sashwire.
    private func reopen() {
        let command = RelaunchPlan.command(processID: host.processID, bundlePath: host.bundlePath)
        if let command {
            do {
                try relauncher.spawn(command)
            } catch {
                // Logged by the relauncher; quitting is still right.
            }
        }
        relauncher.quit()
    }
}
