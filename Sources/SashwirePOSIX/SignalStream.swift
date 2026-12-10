import Foundation

/// Signals as a stream that stops watching when its consumer stops.
///
///     consumer cancelled or stream ended -> watcher.stop()
///                                         -> dispositions put back
///
/// A `SignalWatcher`'s events go on until someone calls `stop()`; this
/// ties that to the stream's life, so a consumer that is cancelled can't
/// leave the signals ignored. The stream ends when watching does, as when
/// the watcher can't watch at all: that means no more signals will come.
public enum SignalStream {
    /// Starts watching `signals` and returns their events, each turned
    /// into an `Event` by `transform`.
    public static func start<Event: Sendable>(
        _ signals: [Int32] = SignalWatcher.defaultSignals,
        as transform: @escaping @Sendable (SignalEvent) -> Event
    ) -> AsyncStream<Event> {
        events(of: SignalWatcher.start(signals), as: transform)
    }

    /// `watcher`'s events, each turned into an `Event` by `transform`;
    /// the stream's termination stops `watcher`.
    static func events<Event: Sendable>(
        of watcher: SignalWatcher,
        as transform: @escaping @Sendable (SignalEvent) -> Event
    ) -> AsyncStream<Event> {
        let (stream, continuation) = AsyncStream.makeStream(of: Event.self)
        let forwarding = Task {
            for await event in watcher.events {
                continuation.yield(transform(event))
            }
            continuation.finish()
        }
        continuation.onTermination = { _ in
            forwarding.cancel()
            watcher.stop()
        }
        return stream
    }
}
