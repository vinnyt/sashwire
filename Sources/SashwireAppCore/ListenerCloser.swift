import Synchronization

// Closes a listener exactly once, however many callers ask: the server's
// cancellation handler and its own teardown both do.
final class ListenerCloser: Sendable {
    private let listener: any Listener
    private let closing = Mutex<Task<Void, Never>?>(nil)

    init(_ listener: any Listener) {
        self.listener = listener
    }

    // Starts the close unless it has started; returns it. Callable from a
    // synchronous cancellation handler. The close runs in its own task,
    // which a cancelled caller doesn't cancel.
    @discardableResult
    func start() -> Task<Void, Never> {
        closing.withLock { closing in
            if let closing {
                return closing
            }

            let task = Task { [listener] in await listener.close() }
            closing = task
            return task
        }
    }

    // Starts the close unless it has started, then waits until it is done.
    func close() async {
        await start().value
    }
}
