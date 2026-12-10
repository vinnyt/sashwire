// Remote Login as setup knows it in this run: unknown until a probe
// answers, then off or accepting. Once a probe is accepted, Remote Login
// stays on for this run, and a skipped Remote Login is never probed.
@MainActor
final class RemoteLoginTracker {
    private let probing: any RemoteLoginProbing

    // What the probes found so far.
    private(set) var state = RemoteLoginState.unknown

    init(probing: any RemoteLoginProbing) {
        self.probing = probing
    }

    // Probes Remote Login unless it's on or `record` skipped it. The
    // answer is folded in after the await, so it can't undo one that came
    // meanwhile.
    func probeIfNeeded(record: SetupRecord) async {
        guard SetupRules.needsProbe(state, record: record) else {
            return
        }

        let probe = await probing.probe()
        state = SetupRules.remoteLogin(state, after: probe)
    }
}
