import SashwireCore
import Synchronization

// The shared windows, by window ID, for the whole app: how many shares
// show each, and the frame it had before a share first fitted it. Every
// session of a server shares one, as they share their
// `SessionDependencies`.
//
// The first share of a window fits it; a share that joins while another
// of the same window remains doesn't, and its picture is scaled to fit
// its pane, so two panes never fight over one window. The frame kept is
// the one from before the first fit, never a fitted one. The last share
// of the window to leave gets it back, to put the window back. The frame
// stays kept until the window is back, so a share that starts meanwhile
// keeps it too, and for good if the window couldn't be put back.
//
//   share A joins   -> fits the window, keeps its frame F
//   share B joins   -> doesn't fit; the window keeps A's size
//   A leaves        -> nothing: B still shows the window
//   B leaves        -> gets F and puts the window back
//   window back     -> forgotten
final class FittedWindows: Sendable {
    // A window's shares, and its frame before it was first fitted.
    private struct Record {
        var shares = 0
        var original: Rect?
    }

    private let records = Mutex<[UInt32: Record]>([:])

    // Counts a share of window `windowID`. True when no other share of it
    // remains, so this share is the one that fits it.
    func join(_ windowID: UInt32) -> Bool {
        records.withLock { records in
            var record = records[windowID] ?? Record()
            record.shares += 1
            records[windowID] = record
            return record.shares == 1
        }
    }

    // Keeps `frame` as window `windowID`'s frame before it was first
    // fitted, unless one is kept already: a frame read after a fit is a
    // fitted one.
    func keep(_ frame: Rect, asOriginalOf windowID: UInt32) {
        records.withLock { records in
            var record = records[windowID] ?? Record()
            record.original = record.original ?? frame
            records[windowID] = record
        }
    }

    // Counts a share of window `windowID` gone. When it was the last,
    // returns the frame to put the window back to, if a share fitted it,
    // and keeps it until `forget(_:)`; nil otherwise.
    func leave(_ windowID: UInt32) -> Rect? {
        records.withLock { records in
            guard var record = records[windowID] else {
                return nil
            }

            record.shares -= 1
            guard record.shares <= 0, let original = record.original else {
                records[windowID] = record.shares > 0 ? record : nil
                return nil
            }

            records[windowID] = record
            return original
        }
    }

    // How many shares of window `windowID` remain.
    func shares(of windowID: UInt32) -> Int {
        records.withLock { $0[windowID]?.shares ?? 0 }
    }

    // Window `windowID` is back as it was before it was fitted: forgets
    // it, unless a share of it started meanwhile.
    func forget(_ windowID: UInt32) {
        records.withLock { records in
            if records[windowID]?.shares ?? 0 <= 0 {
                records[windowID] = nil
            }
        }
    }
}
