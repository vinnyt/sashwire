import SashwireAppCore
import SashwireCore
import Synchronization

/// A `WindowResizing` with one window that keeps within its own minimum
/// and maximum sizes, as an app does: Accessibility doesn't report them,
/// so only the frame read back shows them. It records the frames and
/// origins it is asked for and the windows it is asked about.
public final class FakeResizer: WindowResizing {
    /// How a write answers.
    public enum Answer: Sendable {
        /// It changes the window and answers its frame.
        case acts

        /// It changes nothing and answers `.unanswered`, as when the app is
        /// busy.
        case unanswered

        /// It changes nothing and answers the window's frame, as an app
        /// that ignores the write.
        case ignored
    }

    // What the window answers: the sizing its first reads give, then
    // `sizing`; how its first writes answer, then `.acts`.
    private struct Script {
        var sizings: [WindowSizing]
        var answers: [Answer]
    }

    /// The gate every frame read passes before it answers.
    public let readGate: Gate

    /// The gate every write passes, once recorded, before it acts.
    public let setGate: Gate

    private let window: Mutex<Rect?>
    private let script: Mutex<Script>
    private let sizing: WindowSizing
    private let isFullScreen: Bool
    private let minimum: Size
    private let maximum: Size
    private let setList = WaitableList<Rect>()
    private let moveList = WaitableList<Point>()
    private let targetList = WaitableList<FocusTarget>()

    /// A window at `frame`, or none when nil, sized as `sizing` says once
    /// its first reads gave `sizings`, in full screen or not, that keeps
    /// its size from `minimum` to `maximum`. Its first writes answer as
    /// `answers` says, then act. Reads wait at a gate in `reads` mode, and
    /// writes at one in `sets` mode.
    public init(
        window frame: Rect? = nil,
        sizing: WindowSizing = .resizable,
        sizings: [WindowSizing] = [],
        isFullScreen: Bool = false,
        minimum: Size = Size(width: 0, height: 0),
        maximum: Size = Size(width: .infinity, height: .infinity),
        answers: [Answer] = [],
        reads: Gate.Mode = .open,
        sets: Gate.Mode = .open
    ) {
        window = Mutex(frame)
        script = Mutex(Script(sizings: sizings, answers: answers))
        self.sizing = sizing
        self.isFullScreen = isFullScreen
        self.minimum = minimum
        self.maximum = maximum
        readGate = Gate(reads)
        setGate = Gate(sets)
    }

    /// The window's frame now; nil once it is gone.
    public var frame: Rect? {
        window.withLock { $0 }
    }

    /// The frames asked for, in order.
    public var sets: [Rect] {
        setList.elements
    }

    /// The origins asked for alone, in order.
    public var moves: [Point] {
        moveList.elements
    }

    /// The windows read or written, in order.
    public var targets: [FocusTarget] {
        targetList.elements
    }

    /// Returns once `count` frames were asked for, or the task is
    /// cancelled.
    public func waitForSets(_ count: Int) async {
        await setList.wait(forCount: count)
    }

    /// Moves or resizes the window as the person at the Mac would.
    public func moveByHand(to frame: Rect) {
        window.withLock { $0 = frame }
    }

    /// Closes the window.
    public func close() {
        window.withLock { $0 = nil }
    }

    /// The window's frame, sizing and full-screen state, once past
    /// `readGate`; nil when there is none.
    public func frame(of target: FocusTarget) async -> AXWindowFrame? {
        targetList.append(target)
        await readGate.pass()
        let sizing = script.withLock { $0.sizings.isEmpty ? sizing : $0.sizings.removeFirst() }
        return frame.map { AXWindowFrame(frame: $0, sizing: sizing, isFullScreen: isFullScreen) }
    }

    /// Records `frame`, waits at `setGate`, then moves the window to its
    /// origin and, if it is resizable, gives it `frame`'s size within its
    /// minimum and maximum.
    public func setFrame(_ frame: Rect, of target: FocusTarget) async -> WindowWrite {
        targetList.append(target)
        setList.append(frame)
        await setGate.pass()
        return write { current in
            let size = sizing == .resizable ? kept(frame.size) : current.size
            return Rect(origin: frame.origin, size: size)
        }
    }

    /// Records `origin`, waits at `setGate`, then moves the window there.
    public func setOrigin(_ origin: Point, of target: FocusTarget) async -> WindowWrite {
        targetList.append(target)
        moveList.append(origin)
        await setGate.pass()
        return write { Rect(origin: origin, size: $0.size) }
    }

    // Gives the window the frame `change` makes of it, as the next answer
    // says: `.gone` when there is no window.
    private func write(_ change: (Rect) -> Rect) -> WindowWrite {
        let answer = script.withLock { $0.answers.isEmpty ? .acts : $0.answers.removeFirst() }
        return window.withLock { window in
            guard let current = window else {
                return .gone
            }

            switch answer {
            case .acts:
                let changed = change(current)
                window = changed
                return .frame(changed)
            case .unanswered:
                return .unanswered
            case .ignored:
                return .frame(current)
            }
        }
    }

    // `size` within the window's minimum and maximum.
    private func kept(_ size: Size) -> Size {
        Size(
            width: min(max(size.width, minimum.width), maximum.width),
            height: min(max(size.height, minimum.height), maximum.height))
    }
}
