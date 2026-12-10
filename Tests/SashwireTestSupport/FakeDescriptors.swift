import SashwireAppCore
import Synchronization

/// `DescriptorCalls` that open and change nothing. It records each call, in
/// order, and fails the one a test names.
public final class FakeDescriptors: DescriptorCalls {
    /// One call made.
    public enum Call: Equatable, Sendable {
        /// `openNull()`.
        case openNull

        /// `duplicate(_:onto:)`.
        case duplicate(Int32, onto: Int32)

        /// `close(_:)`.
        case close(Int32)
    }

    /// Which call fails.
    public enum Failing: Sendable {
        /// Opening `/dev/null`.
        case openNull

        /// Duplicating onto this descriptor.
        case duplicate(onto: Int32)
    }

    /// The error a failing call throws.
    public struct Failure: Error {}

    private let null: Int32
    private let failing: Failing?
    private let recorded = Mutex<[Call]>([])

    /// Calls for which `/dev/null` opens as `null`, and `failing`, if
    /// any, fails.
    public init(null: Int32 = 7, failing: Failing? = nil) {
        self.null = null
        self.failing = failing
    }

    /// Every call made, in order.
    public var calls: [Call] {
        recorded.withLock { $0 }
    }

    /// Records the call, then answers `null` or throws `Failure`.
    public func openNull() throws -> Int32 {
        recorded.withLock { $0.append(.openNull) }
        if case .openNull = failing {
            throw Failure()
        }

        return null
    }

    /// Records the call, then throws `Failure` if it is the one failing.
    public func duplicate(_ descriptor: Int32, onto target: Int32) throws {
        recorded.withLock { $0.append(.duplicate(descriptor, onto: target)) }
        if case .duplicate(onto: target) = failing {
            throw Failure()
        }
    }

    /// Records the call.
    public func close(_ descriptor: Int32) {
        recorded.withLock { $0.append(.close(descriptor)) }
    }
}
