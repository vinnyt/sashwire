import Foundation
import SashwireAppCore
import SashwireCore
import Synchronization

/// A `BackdropMaking` that records each backdrop asked for and answers
/// with one byte value throughout, with none, or with too few bytes.
public final class FakeBackdrops: BackdropMaking {
    /// How backdrops are answered.
    public enum Answer: Sendable {
        /// Every byte is this value.
        case filled(UInt8)

        /// No backdrop can be made.
        case fails

        /// Fewer bytes than the size asks for.
        case short
    }

    /// One backdrop asked for: of the frame numbered `sequence`, at `size`.
    public struct Request: Equatable, Sendable {
        /// The frame's sequence number.
        public let sequence: UInt64

        /// The backdrop's size.
        public let size: PixelSize

        /// A backdrop of frame `sequence` at `size`.
        public init(sequence: UInt64, size: PixelSize) {
            self.sequence = sequence
            self.size = size
        }
    }

    private let answer: Answer
    private let requests = Mutex<[Request]>([])

    /// Backdrops answered with `answer`.
    public init(_ answer: Answer = .filled(0x11)) {
        self.answer = answer
    }

    /// The backdrops asked for, in order.
    public var made: [Request] {
        requests.withLock { $0 }
    }

    /// Records the request, then answers as scripted.
    public func backdrop(of frame: Frame, size: PixelSize) -> Data? {
        requests.withLock { $0.append(Request(sequence: frame.sequence, size: size)) }
        switch answer {
        case .filled(let byte):
            return Data(repeating: byte, count: size.width * size.height * Frame.bytesPerPixel)
        case .fails:
            return nil
        case .short:
            return Data(count: Frame.bytesPerPixel)
        }
    }
}
