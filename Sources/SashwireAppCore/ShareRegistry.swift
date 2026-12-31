import SashwireCore

/// A window being shared, as the menu lists it.
///
/// The strings are raw text from other apps and the CLI: the menu shows
/// them only through `MenuText`.
public struct Share: Equatable, Sendable {
    /// The share's ID, unique within the registry that made it.
    public let id: UInt64

    /// The shared window's app.
    public let appName: String

    /// The shared window's title.
    public let windowTitle: String

    /// Where the CLI's SSH session comes from. Display only, never a
    /// security input.
    public let sshClient: ShareClient

    /// Where the window was before it was brought here. Nil when it was
    /// already on the Mac's screen.
    public let origin: WindowPlace?

    /// Share `id`.
    public init(
        id: UInt64, appName: String, windowTitle: String, sshClient: ShareClient,
        origin: WindowPlace? = nil
    ) {
        self.id = id
        self.appName = appName
        self.windowTitle = windowTitle
        self.sshClient = sshClient
        self.origin = origin
    }
}

/// Where a share's SSH session connects from, as the menu shows it.
public enum ShareClient: Equatable, Sendable {
    /// Read from the session process's own connection, which nothing the
    /// SSH user sets can change.
    case verified(SessionClient)

    /// Only the CLI's word: the client address in its `SSH_CONNECTION`,
    /// which the SSH user can set to anything. Nil when it said nothing.
    case reported(String?)
}

/// Why every share is stopped from outside its session. Each CLI is
/// told.
public enum StopReason: Equatable, Sendable {
    /// The person at the Mac chose Stop all sharing.
    case stoppedAtMac

    /// The person at the Mac turned remote viewing off.
    case remoteViewingOff
}

/// The windows being shared, in the order they started. Reports every
/// change, so the menu can redraw, and stops every share at once.
public actor ShareRegistry {
    // A share, and what stops it from outside its session.
    private struct Entry {
        let share: Share
        let stop: @Sendable (ErrorReply) async -> Void
    }

    private let onChange: @Sendable ([Share]) -> Void
    private var entries: [Entry] = []
    private var lastID: UInt64 = 0

    /// An empty registry that calls `onChange` with all shares after each
    /// change.
    public init(onChange: @escaping @Sendable ([Share]) -> Void) {
        self.onChange = onChange
    }

    /// Adds a share and returns its new ID. `onStop` stops the share and
    /// sends its CLI the reply it gets; it must stop this share only, and
    /// do nothing once the share has stopped. A share its session hasn't
    /// started yet must stop as soon as it starts.
    public func add(
        appName: String, windowTitle: String, sshClient: ShareClient,
        origin: WindowPlace? = nil,
        onStop: @escaping @Sendable (ErrorReply) async -> Void
    ) -> UInt64 {
        lastID += 1
        let share = Share(
            id: lastID, appName: appName, windowTitle: windowTitle, sshClient: sshClient,
            origin: origin)
        entries.append(Entry(share: share, stop: onStop))
        onChange(current())
        return lastID
    }

    /// Removes share `id`. An unknown ID changes nothing and reports
    /// nothing.
    public func remove(_ id: UInt64) {
        guard let index = entries.firstIndex(where: { $0.share.id == id }) else {
            return
        }

        entries.remove(at: index)
        onChange(current())
    }

    /// Runs every share's `onStop` at once with the reply for `reason`,
    /// and returns once all have finished. Each removes its own share; one
    /// its session hasn't started yet stops, and is removed, once started.
    public func stopAll(_ reason: StopReason) async {
        let reply = SessionReplies.stopped(reason)
        // Taken first: each stopper removes its entry while this waits.
        let stoppers = entries.map(\.stop)
        await withDiscardingTaskGroup { group in
            for stop in stoppers {
                group.addTask {
                    await stop(reply)
                }
            }
        }
    }

    /// The shares, in the order they were added.
    public func current() -> [Share] {
        entries.map(\.share)
    }
}
