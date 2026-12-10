import Synchronization

/// The places for refused CLIs that the app holds open after telling them
/// why, shared by every session. A refusal that finds no place free is
/// closed at once, so a program making many refused connections ties up
/// at most `limit` of them, and their threads, at a time.
public final class HeldRefusals: Sendable {
    /// Places by default.
    public static let defaultLimit = 8

    private let limit: Int
    private let held = Mutex(0)

    /// `limit` places, all free.
    public init(limit: Int = defaultLimit) {
        self.limit = limit
    }

    /// Takes a place: true if one was free, false if all `limit` are held.
    public func take() -> Bool {
        held.withLock { held in
            guard held < limit else {
                return false
            }

            held += 1
            return true
        }
    }

    /// Gives back a place `take()` gave.
    public func release() {
        held.withLock { $0 -= 1 }
    }
}
