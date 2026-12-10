import Darwin
import SashwireAppCore
import SashwirePOSIX

/// `DescriptorCalls` as the system calls `open`, `dup2` and `close`.
public struct SystemDescriptorCalls: DescriptorCalls {
    /// The system's calls.
    public init() {}

    /// `open("/dev/null", O_RDWR)`. Throws `SystemError` when it fails.
    public func openNull() throws -> Int32 {
        let descriptor = open("/dev/null", O_RDWR)
        guard descriptor != -1 else {
            throw SystemError(call: "open", code: errno)
        }

        return descriptor
    }

    /// `dup2(descriptor, target)`. Throws `SystemError` when it fails.
    public func duplicate(_ descriptor: Int32, onto target: Int32) throws {
        guard dup2(descriptor, target) != -1 else {
            throw SystemError(call: "dup2", code: errno)
        }
    }

    /// `close(descriptor)`.
    public func close(_ descriptor: Int32) {
        _ = Darwin.close(descriptor)
    }
}
