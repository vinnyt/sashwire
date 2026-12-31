import SashwireAppCore
import Synchronization

/// A call a `FakeBringing` answered.
public enum BringCall: Equatable, Sendable {
    /// `unminimise(_:)` of the window with this ID.
    case unminimise(UInt32)

    /// `minimise(_:)` of the window with this ID.
    case minimise(UInt32)

    /// `unhide(pid:)` of the app with this process ID.
    case unhide(Int32)

    /// `hide(pid:)` of the app with this process ID.
    case hide(Int32)
}

/// A `WindowBringing` that answers from a script and records each call.
public final class FakeBringing: WindowBringing {
    // The answers not given yet, one list for each kind of call.
    private struct Script {
        var unminimise: [AXStep]
        var minimise: [AXStep]
        var unhide: [AXStep]
        var hide: [AXStep]
    }

    private let script: Mutex<Script>
    private let callList = Mutex<[BringCall]>([])
    private let noting: @Sendable (BringCall) -> Void

    /// Each kind of call answers its list in order, then its last answer
    /// for good; an empty list answers `.succeeded`. `noting` sees each
    /// call, once recorded, before it answers.
    public init(
        unminimise: [AXStep] = [],
        minimise: [AXStep] = [],
        unhide: [AXStep] = [],
        hide: [AXStep] = [],
        noting: @escaping @Sendable (BringCall) -> Void = { _ in }
    ) {
        script = Mutex(
            Script(unminimise: unminimise, minimise: minimise, unhide: unhide, hide: hide))
        self.noting = noting
    }

    /// The calls, in order.
    public var calls: [BringCall] {
        callList.withLock { $0 }
    }

    /// The next answer for taking `target`'s window out of the Dock.
    public func unminimise(_ target: FocusTarget) async -> AXStep {
        answer(.unminimise(target.windowID)) { $0.unminimise.next() }
    }

    /// The next answer for minimising `target`'s window.
    public func minimise(_ target: FocusTarget) async -> AXStep {
        answer(.minimise(target.windowID)) { $0.minimise.next() }
    }

    /// The next answer for unhiding the app with process ID `pid`.
    public func unhide(pid: Int32) async -> AXStep {
        answer(.unhide(pid)) { $0.unhide.next() }
    }

    /// The next answer for hiding the app with process ID `pid`.
    public func hide(pid: Int32) async -> AXStep {
        answer(.hide(pid)) { $0.hide.next() }
    }

    // Records `call`, shows it to `noting`, then takes its answer from the
    // script with `next`.
    private func answer(_ call: BringCall, _ next: (inout Script) -> AXStep) -> AXStep {
        callList.withLock { $0.append(call) }
        noting(call)
        return script.withLock { next(&$0) }
    }
}

extension [AXStep] {
    // The first answer, removed unless it is the last; `.succeeded` when
    // there are none.
    fileprivate mutating func next() -> AXStep {
        count > 1 ? removeFirst() : first ?? .succeeded
    }
}
