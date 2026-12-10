import Synchronization

/// Keeps the display awake exactly while anything is shared, so the
/// Mac's screen doesn't sleep and lock under a remote session.
///
/// It hears the share count after each change to the shares, in order. A
/// block macOS refused is tried again at the next change.
public final class AwakeKeeper: Sendable {
    // Whether the blocker's block is held, or the keeper has stopped for
    // good.
    private enum Hold {
        case released
        case held
        case stopped
    }

    private let blocker: any DisplaySleepBlocking
    private let hold = Mutex(Hold.released)

    /// A keeper that holds `blocker`'s block while anything is shared.
    public init(blocker: any DisplaySleepBlocking) {
        self.blocker = blocker
    }

    /// Holds the block when `count` is above zero and it isn't held, and
    /// releases it at zero. Does nothing once stopped.
    public func sharesChanged(count: Int) {
        hold.withLock { hold in
            switch (hold, count > 0) {
            case (.released, true):
                hold = blocker.block() ? .held : .released
            case (.held, false):
                blocker.unblock()
                hold = .released
            case (.released, false), (.held, true), (.stopped, _):
                break
            }
        }
    }

    /// Releases a held block, for good: a count that arrives afterwards,
    /// as sessions end while the app quits, holds nothing.
    public func stop() {
        hold.withLock { hold in
            if case .held = hold {
                blocker.unblock()
            }
            hold = .stopped
        }
    }
}
