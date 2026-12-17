import SashwireAppCore
import Synchronization

/// A `PlaceReading` with fixed answers. It records each read.
public final class FakePlaces: PlaceReading {
    private let hidden: Set<Int32>
    private let minimised: [UInt32: MinimisedState]
    private let hiddenList = Mutex<[Int32]>([])
    private let minimisedList = Mutex<[FocusTarget]>([])

    /// The apps with process IDs in `hidden` are hidden; each window in
    /// `minimised` answers its state there, and any other `.notMinimised`.
    public init(hidden: Set<Int32> = [], minimised: [UInt32: MinimisedState] = [:]) {
        self.hidden = hidden
        self.minimised = minimised
    }

    /// The process IDs asked whether their app is hidden, in order.
    public var hiddenReads: [Int32] {
        hiddenList.withLock { $0 }
    }

    /// The windows asked whether they are minimised, in order.
    public var minimisedReads: [FocusTarget] {
        minimisedList.withLock { $0 }
    }

    /// Whether `pid` is among the hidden apps.
    public func isHidden(pid: Int32) async -> Bool {
        hiddenList.withLock { $0.append(pid) }
        return hidden.contains(pid)
    }

    /// The state given for `target`'s window, or `.notMinimised`.
    public func minimisedState(of target: FocusTarget) async -> MinimisedState {
        minimisedList.withLock { $0.append(target) }
        return minimised[target.windowID] ?? .notMinimised
    }
}
