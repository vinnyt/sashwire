import SashwireCore
import Synchronization

// Hands a stop from the registry to a share that may not be installed in
// its session yet. `ShareRegistry` lists the share, and may run its
// stopper, before the session installs it: a stop that comes then is
// kept, and the session stops the share as soon as it is installed. So a
// share the menu lists when every share stops always stops, with one
// reply.
final class ShareStopSlot: Sendable {
    private enum State {
        // Listed, not installed yet.
        case pending

        // Installed with this registry ID.
        case installed(UInt64)

        // Stopped before it was installed: the install stops it, and
        // tells the CLI this.
        case stopRequested(ErrorReply)
    }

    private let state = Mutex(State.pending)

    // The ID to take the share by, once it is installed. Before that,
    // keeps `reply` for `installed(_:)`, unless an earlier stop's is kept
    // already, and returns nil; so does every stop once one was kept.
    func stop(with reply: ErrorReply) -> UInt64? {
        state.withLock { state in
            switch state {
            case .installed(let id):
                return id
            case .pending:
                state = .stopRequested(reply)
                return nil
            case .stopRequested:
                return nil
            }
        }
    }

    // Notes that the share is installed as `id`. Returns the reply of a
    // stop that came before, if any: the caller stops the share with it.
    func installed(_ id: UInt64) -> ErrorReply? {
        state.withLock { state in
            if case .stopRequested(let reply) = state {
                return reply
            }

            state = .installed(id)
            return nil
        }
    }
}
