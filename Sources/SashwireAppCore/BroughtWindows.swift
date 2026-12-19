import Synchronization

// What showing a window that wasn't on the Mac's screen changed there, to
// send back once its shares end.
struct BroughtChange: OptionSet, Equatable, Sendable {
    let rawValue: UInt8

    // The window was taken out of the Dock.
    static let unminimised = BroughtChange(rawValue: 1 << 0)

    // The window's app was unhidden.
    static let unhidApp = BroughtChange(rawValue: 1 << 1)
}

// The shown windows, by window ID, for the whole app: how many shares show
// each, and what showing them changed on the Mac. Every session of a
// server shares one, as they share their `SessionDependencies`.
//
// A window taken out of the Dock goes back there once its last share
// ends. An app unhidden is hidden again only once no share of any of its
// windows remains, as hiding it hides them all. What is to be sent back
// stays kept until `forget(_:of:)`, so a share that starts meanwhile
// stands in the way, keeps it, and sends it back when it ends.
//
//   share A of window 42 joins   -> app 100 was unhidden for it
//   share B of window 43 joins   -> nothing changed for it
//   A leaves                     -> nothing: B still shows app 100
//   B leaves                     -> hide app 100
//   app 100 hidden               -> forgotten
final class BroughtWindows: Sendable {
    // A window's app, its shares, and whether a show took it out of the
    // Dock.
    private struct Record {
        let pid: Int32
        var shares = 0
        var isUnminimised = false
    }

    // The windows, by window ID, and the apps a show unhid, by process ID.
    private struct Records {
        var windows: [UInt32: Record] = [:]
        var unhidApps: Set<Int32> = []

        // What is kept to send back for `target`'s window and its app.
        func kept(for target: FocusTarget) -> BroughtChange {
            var kept: BroughtChange = []
            if windows[target.windowID]?.isUnminimised == true {
                kept.insert(.unminimised)
            }
            if unhidApps.contains(target.pid) {
                kept.insert(.unhidApp)
            }
            return kept
        }

        // `change` but for what a share stands in the way of: a share of
        // the window for `.unminimised`, of any of its app's windows for
        // `.unhidApp`.
        func sendable(_ change: BroughtChange, of target: FocusTarget) -> BroughtChange {
            var free = change
            if windows[target.windowID]?.shares ?? 0 > 0 {
                free.remove(.unminimised)
            }
            if windows.values.contains(where: { $0.pid == target.pid && $0.shares > 0 }) {
                free.remove(.unhidApp)
            }
            return free
        }

        // Drops window `windowID`'s record once it has no share and
        // nothing kept.
        mutating func tidy(_ windowID: UInt32) {
            if let record = windows[windowID], record.shares <= 0, !record.isUnminimised {
                windows[windowID] = nil
            }
        }
    }

    private let records = Mutex(Records())

    // Counts a share of `target`'s window, and keeps `change`, what
    // showing it changed.
    func join(_ target: FocusTarget, change: BroughtChange) {
        records.withLock { records in
            var record = records.windows[target.windowID] ?? Record(pid: target.pid)
            record.shares += 1
            record.isUnminimised = record.isUnminimised || change.contains(.unminimised)
            records.windows[target.windowID] = record
            if change.contains(.unhidApp) {
                records.unhidApps.insert(target.pid)
            }
        }
    }

    // Counts a share of `target`'s window gone. Returns what to send back
    // now, which stays kept until `forget(_:of:)`: `.unminimised` when this
    // was the window's last share and a show took it out of the Dock;
    // `.unhidApp` when no share of any of its app's windows remains and a
    // show unhid the app. A window never joined gives nothing back.
    func leave(_ target: FocusTarget) -> BroughtChange {
        records.withLock { records in
            guard var record = records.windows[target.windowID], record.shares > 0 else {
                return []
            }

            record.shares -= 1
            records.windows[target.windowID] = record
            let back = records.sendable(records.kept(for: target), of: target)
            records.tidy(target.windowID)
            return back
        }
    }

    // The part of `change`, of `target`'s window, that no share stands in
    // the way of now.
    func sendable(_ change: BroughtChange, of target: FocusTarget) -> BroughtChange {
        records.withLock { $0.sendable(change, of: target) }
    }

    // `change` of `target`'s window was sent back, or given up: forgets it,
    // but for what a share started meanwhile stands in the way of, which
    // that share's leave gives back.
    func forget(_ change: BroughtChange, of target: FocusTarget) {
        records.withLock { records in
            let gone = records.sendable(change, of: target)
            if gone.contains(.unminimised) {
                records.windows[target.windowID]?.isUnminimised = false
            }
            if gone.contains(.unhidApp) {
                records.unhidApps.remove(target.pid)
            }
            records.tidy(target.windowID)
        }
    }
}
