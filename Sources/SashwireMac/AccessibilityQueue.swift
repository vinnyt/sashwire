import Dispatch

// Serial queues for Accessibility calls, so a slow app holds one, not a
// pooled thread: a press's calls on `input`, the tracker's on `tracker`,
// fitting the shared window to its pane on `frames`, asking whether listed
// windows are minimised on `places`, and finding Sashwire's row in System
// Settings on `settings`.
enum AccessibilityQueue {
    static let input = DispatchQueue(label: "org.vinnyt.sashwire.accessibility")
    static let tracker = DispatchQueue(label: "org.vinnyt.sashwire.accessibility.tracker")
    static let frames = DispatchQueue(label: "org.vinnyt.sashwire.accessibility.frames")
    static let places = DispatchQueue(label: "org.vinnyt.sashwire.accessibility.places")
    static let settings = DispatchQueue(label: "org.vinnyt.sashwire.accessibility.settings")

    // `work`'s result, run on `queue`.
    static func run<Value: Sendable>(
        on queue: DispatchQueue = input, _ work: @escaping @Sendable () -> Value
    ) async -> Value {
        await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: work())
            }
        }
    }
}
