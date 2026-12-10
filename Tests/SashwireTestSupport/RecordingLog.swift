import SashwireAppCore

/// A `SessionLog` that keeps every event, for tests to read and wait on.
public final class RecordingLog: SessionLog {
    private let list = WaitableList<SessionEvent>()

    /// An empty log.
    public init() {}

    /// The events, in the order recorded.
    public var events: [SessionEvent] {
        list.elements
    }

    /// Keeps `event`.
    public func record(_ event: SessionEvent) {
        list.append(event)
    }

    /// Returns once `event` was recorded, or the task is cancelled.
    public func wait(for event: SessionEvent) async {
        await list.wait { $0.contains(event) }
    }

    /// Returns once `event` was recorded `count` times, or the task is
    /// cancelled.
    public func wait(for event: SessionEvent, count: Int) async {
        await list.wait { events in events.filter { $0 == event }.count >= count }
    }
}
