import SashwireCLI
import Synchronization

/// `StandardStreams` that write nowhere. They record every write and
/// answer each stream with a scripted delivery.
public final class FakeStreams: StandardStreams {
    /// One write: the text and the stream it went to.
    public struct Write: Equatable, Sendable {
        /// The stream written to.
        public let stream: StandardStream

        /// The text written.
        public let text: String

        /// A write of `text` to `stream`.
        public init(_ stream: StandardStream, _ text: String) {
            self.stream = stream
            self.text = text
        }
    }

    private let output: OutputDelivery
    private let error: OutputDelivery
    private let writes = Mutex<[Write]>([])

    /// Streams whose writes go as `output` and `error` say.
    public init(output: OutputDelivery = .written, error: OutputDelivery = .written) {
        self.output = output
        self.error = error
    }

    /// Every write, in order.
    public var written: [Write] {
        writes.withLock { $0 }
    }

    /// Records the write and answers with `stream`'s delivery.
    public func write(_ text: String, to stream: StandardStream) async -> OutputDelivery {
        writes.withLock { $0.append(Write(stream, text)) }
        return stream == .output ? output : error
    }
}
