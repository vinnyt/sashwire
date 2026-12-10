import Foundation
import SashwireCLI
import SashwireCore
import Synchronization

/// A `ServerPeer` whose readings follow a script; once it is used up, the
/// last reading repeats. For each reading taken it notes how many times
/// `link`'s `receive()` had been called, so a test can tell when it was
/// taken.
public final class FakeServerPeer: ServerPeer {
    private struct State {
        var script: [ServerReading?]
        var last: ServerReading?
        var receives: [Int] = []
    }

    private let link: FakeLink?
    private let state: Mutex<State>

    /// A peer read as `readings`, in order, on the server's end of `link`.
    public init(_ readings: [ServerReading?], link: FakeLink? = nil) {
        self.link = link
        state = Mutex(State(script: readings, last: readings.last.flatMap { $0 }))
    }

    /// Sashwire.app running as `uid`, in the process audit token `token`
    /// names.
    public static func sashwire(uid: UInt32, token: UInt8 = 1) -> ServerReading {
        reading(token: token, ServerFacts(uid: uid, signature: .satisfiesRequirement))
    }

    /// The process audit token `token` names, which `facts` describe.
    public static func reading(token: UInt8, _ facts: ServerFacts) -> ServerReading {
        ServerReading(auditToken: Data(repeating: token, count: 32), facts: facts)
    }

    /// For each reading taken, in order, how many times the link's
    /// `receive()` had been called by then.
    public var receivesBeforeReadings: [Int] {
        state.withLock { $0.receives }
    }

    /// The next scripted reading, or the last one again.
    public func reading() -> ServerReading? {
        let receives = link?.receiveCount ?? 0
        return state.withLock { state in
            state.receives.append(receives)
            return state.script.isEmpty ? state.last : state.script.removeFirst()
        }
    }
}
