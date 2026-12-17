import SashwireAppCore
import Synchronization

/// A `PlaceReading` with fixed answers. It records each read.
public final class FakePlaces: PlaceReading {
    /// The gate every hidden read passes, once recorded, before it
    /// answers.
    public let hiddenGate: Gate

    private let hidden: Set<Int32>
    private let minimised: [UInt32: MinimisedState]
    private let unread: Set<UInt32>
    private let hiddenList = Mutex<[Int32]>([])
    private let minimisedList = Mutex<[FocusTarget]>([])
    private let batchList = Mutex<[[FocusTarget]]>([])

    /// The apps with process IDs in `hidden` are hidden; each window in
    /// `minimised` answers its state there, and any other `.notMinimised`.
    /// A read of several windows leaves out those in `unread`. Hidden reads
    /// wait at `hiddenGate` in `reads` mode.
    public init(
        hidden: Set<Int32> = [],
        minimised: [UInt32: MinimisedState] = [:],
        unread: Set<UInt32> = [],
        reads: Gate.Mode = .open
    ) {
        self.hidden = hidden
        self.minimised = minimised
        self.unread = unread
        hiddenGate = Gate(reads)
    }

    /// The process IDs asked whether their app is hidden, in order.
    public var hiddenReads: [Int32] {
        hiddenList.withLock { $0 }
    }

    /// The windows asked one at a time whether they are minimised, in
    /// order.
    public var minimisedReads: [FocusTarget] {
        minimisedList.withLock { $0 }
    }

    /// The windows each read of several asked about, one list per read, in
    /// order.
    public var minimisedBatchReads: [[FocusTarget]] {
        batchList.withLock { $0 }
    }

    /// Whether `pid` is among the hidden apps.
    public func isHidden(pid: Int32) async -> Bool {
        hiddenList.withLock { $0.append(pid) }
        await hiddenGate.pass()
        return hidden.contains(pid)
    }

    /// The state given for `target`'s window, or `.notMinimised`.
    public func minimisedState(of target: FocusTarget) async -> MinimisedState {
        minimisedList.withLock { $0.append(target) }
        return state(of: target.windowID)
    }

    /// The state of each of `targets`' windows, but those in `unread`.
    public func minimisedStates(of targets: [FocusTarget]) async -> [UInt32: MinimisedState] {
        batchList.withLock { $0.append(targets) }
        let read = targets.map(\.windowID).filter { !unread.contains($0) }
        return Dictionary(read.map { ($0, state(of: $0)) }) { first, _ in first }
    }

    // The state given for window `windowID`, or `.notMinimised`.
    private func state(of windowID: UInt32) -> MinimisedState {
        minimised[windowID] ?? .notMinimised
    }
}
