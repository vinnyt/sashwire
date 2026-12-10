import Synchronization

/// A list any task can append to and a test can wait on, so a test waits
/// for something to happen rather than for time to pass.
public final class WaitableList<Element: Sendable>: Sendable {
    // A task waiting until `isReady` holds for the elements.
    private struct Waiter {
        let isReady: @Sendable ([Element]) -> Bool
        let wake: AsyncStream<Void>.Continuation
    }

    private struct State {
        var elements: [Element] = []
        var waiters: [Waiter] = []
    }

    private let state = Mutex(State())

    /// An empty list.
    public init() {}

    /// The elements, in the order appended.
    public var elements: [Element] {
        state.withLock { $0.elements }
    }

    /// Appends `element`, then wakes every waiter whose condition now holds.
    public func append(_ element: Element) {
        let ready = state.withLock { state in
            state.elements.append(element)
            let elements = state.elements
            let firstReady = state.waiters.partition { $0.isReady(elements) }
            defer { state.waiters.removeSubrange(firstReady...) }
            return Array(state.waiters[firstReady...])
        }

        for waiter in ready {
            waiter.wake.finish()
        }
    }

    /// Returns once `isReady` holds for the elements, or once the task is
    /// cancelled (as when a test runs out of time).
    public func wait(until isReady: @escaping @Sendable ([Element]) -> Bool) async {
        let (stream, wake) = AsyncStream<Void>.makeStream()
        let waiting = state.withLock { state in
            guard !isReady(state.elements) else {
                return false
            }

            state.waiters.append(Waiter(isReady: isReady, wake: wake))
            return true
        }
        guard waiting else {
            return
        }

        // Ends when `append` finishes the stream or the task is cancelled.
        for await _ in stream {}
    }

    /// Returns once the list holds at least `count` elements, or once the
    /// task is cancelled.
    public func wait(forCount count: Int) async {
        await wait { $0.count >= count }
    }
}
