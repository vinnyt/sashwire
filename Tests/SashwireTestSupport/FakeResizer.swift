import SashwireAppCore
import SashwireCore
import Synchronization

/// A `WindowResizing` with one window that keeps within its own minimum
/// and maximum sizes, as an app does: Accessibility doesn't report them,
/// so only the frame read back shows them. It records the frames it is
/// asked for and the windows it is asked about.
public final class FakeResizer: WindowResizing {
    /// The gate every frame read passes before it answers.
    public let readGate: Gate

    /// The gate every `setFrame` passes, once recorded, before it acts.
    public let setGate: Gate

    private let window: Mutex<Rect?>
    private let isResizable: Bool
    private let minimum: Size
    private let maximum: Size
    private let setList = WaitableList<Rect>()
    private let targetList = WaitableList<FocusTarget>()

    /// A window at `frame`, or none when nil, that is resizable or not,
    /// and keeps its size from `minimum` to `maximum`. Reads wait at a
    /// gate in `reads` mode, and sets at one in `sets` mode.
    public init(
        window frame: Rect? = nil,
        isResizable: Bool = true,
        minimum: Size = Size(width: 0, height: 0),
        maximum: Size = Size(width: .infinity, height: .infinity),
        reads: Gate.Mode = .open,
        sets: Gate.Mode = .open
    ) {
        window = Mutex(frame)
        self.isResizable = isResizable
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

    /// The windows read or set, in order.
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

    /// The window's frame and whether it is resizable, once past
    /// `readGate`; nil when there is none.
    public func frame(of target: FocusTarget) async -> AXWindowFrame? {
        targetList.append(target)
        await readGate.pass()
        return frame.map { AXWindowFrame(frame: $0, isResizable: isResizable) }
    }

    /// Records `frame`, waits at `setGate`, then moves the window to its
    /// origin and, if it is resizable, gives it `frame`'s size within its
    /// minimum and maximum. The window's frame then; nil when there is
    /// none.
    public func setFrame(_ frame: Rect, of target: FocusTarget) async -> Rect? {
        targetList.append(target)
        setList.append(frame)
        await setGate.pass()
        return window.withLock { window in
            guard let current = window else {
                return nil
            }

            let size = isResizable ? kept(frame.size) : current.size
            window = Rect(origin: frame.origin, size: size)
            return window
        }
    }

    // `size` within the window's minimum and maximum.
    private func kept(_ size: Size) -> Size {
        Size(
            width: min(max(size.width, minimum.width), maximum.width),
            height: min(max(size.height, minimum.height), maximum.height))
    }
}
