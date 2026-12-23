import SashwireAppCore
import Synchronization

/// What setup asked of macOS, in order.
public enum SetupSystemCall: Equatable, Sendable {
    /// Asked for Screen Recording.
    case askForScreenRecording

    /// Opened a System Settings page.
    case open(SettingsPane)

    /// Probed Remote Login.
    case probe
}

/// System Settings, the request for Screen Recording and the Remote Login
/// probe, recorded in one list so a test sees their order.
public final class FakeSetupSystem: SettingsOpening, PermissionAsking, RemoteLoginProbing {
    private struct State {
        var calls: [SetupSystemCall] = []
        var probes: [RemoteLoginProbe]
    }

    private let state: Mutex<State>
    private let gate: Gate

    /// Probes answer `probes` in order, the last one repeating. Each probe
    /// waits at `gate` before it answers.
    public init(probes: [RemoteLoginProbe] = [.notAccepted], gate: Gate = Gate(.open)) {
        state = Mutex(State(probes: probes))
        self.gate = gate
    }

    /// Every call, in order.
    public var calls: [SetupSystemCall] {
        state.withLock { $0.calls }
    }

    /// Records the page opened.
    public func open(_ pane: SettingsPane) {
        record(.open(pane))
    }

    /// Records the request.
    public func askForScreenRecording() {
        record(.askForScreenRecording)
    }

    /// Records the probe, waits at the gate, then gives the next answer.
    public func probe() async -> RemoteLoginProbe {
        let answer = state.withLock { state in
            state.calls.append(.probe)
            let answer = state.probes.first ?? .notAccepted
            if state.probes.count > 1 {
                state.probes.removeFirst()
            }
            return answer
        }

        await gate.pass()
        return answer
    }

    private func record(_ call: SetupSystemCall) {
        state.withLock { $0.calls.append(call) }
    }
}
