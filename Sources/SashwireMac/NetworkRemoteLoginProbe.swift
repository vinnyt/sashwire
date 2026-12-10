import Dispatch
import Network
import SashwireAppCore
import SashwireCore
import Synchronization

/// Checks for Remote Login with a TCP connection to this Mac's SSH port
/// over loopback, through the Network framework.
public struct NetworkRemoteLoginProbe: RemoteLoginProbing {
    private static let queueLabel = CodeRequirements.appIdentifier + ".remote-login-probe"
    private static let timeoutSeconds = RemoteLoginCheck.timeout / .seconds(1)

    /// A probe that opens a new connection each time.
    public init() {}

    /// The first answer `RemoteLoginProbe(connection:)` gives as the
    /// connection's states arrive, or after `RemoteLoginCheck.timeout`. A
    /// refused connection answers at once. The connection is cancelled
    /// once answered.
    public func probe() async -> RemoteLoginProbe {
        // A port the Network framework can't represent can't connect.
        guard let port = NWEndpoint.Port(rawValue: RemoteLoginCheck.port) else {
            return .notAccepted
        }

        let connection = NWConnection(
            host: NWEndpoint.Host(RemoteLoginCheck.host), port: port, using: .tcp)
        let queue = DispatchQueue(label: Self.queueLabel)
        let answer = await withCheckedContinuation { continuation in
            let reply = ProbeReply(continuation)
            connection.stateUpdateHandler = { state in
                reply.offer(Self.connectionState(state))
            }
            queue.asyncAfter(deadline: .now() + Self.timeoutSeconds) {
                reply.offer(.timedOut)
            }
            connection.start(queue: queue)
        }

        connection.cancel()
        return answer
    }

    // `state`, case for case. Nil for a state newer than this build, which
    // gives no answer: the timeout does.
    private static func connectionState(_ state: NWConnection.State) -> ProbeConnectionState? {
        switch state {
        case .setup:
            return .setup
        case .preparing:
            return .preparing
        case .ready:
            return .ready
        case .waiting:
            return .waiting
        case .failed:
            return .failed
        case .cancelled:
            return .cancelled
        @unknown default:
            return nil
        }
    }
}

// Resumes a probe exactly once, with the first answer a state gives.
private final class ProbeReply: Sendable {
    private let continuation: Mutex<CheckedContinuation<RemoteLoginProbe, Never>?>

    init(_ continuation: CheckedContinuation<RemoteLoginProbe, Never>) {
        self.continuation = Mutex(continuation)
    }

    // Resumes with `state`'s answer, unless there is no state, it gives no
    // answer yet, or the probe has already resumed.
    func offer(_ state: ProbeConnectionState?) {
        guard let state, let answer = RemoteLoginProbe(connection: state) else {
            return
        }

        let waiting = continuation.withLock { $0.take() }
        waiting?.resume(returning: answer)
    }
}
