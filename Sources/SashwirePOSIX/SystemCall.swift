import Foundation

/// A system call that failed: its name and the `errno` it set.
public struct SystemError: Error, Equatable, Sendable {
    /// The call that failed, such as `"write"`.
    public let call: String

    /// The `errno` value it failed with, such as `EPIPE`.
    public let code: Int32

    /// The error of `call` failing with `code`.
    public init(call: String, code: Int32) {
        self.call = call
        self.code = code
    }
}

// Every system call's result goes through here, so turning a failure into
// a typed error happens in one tested place.
enum SystemCall {
    // `result`, or the error of `call` with the current errno when `result`
    // is -1.
    static func check(_ result: Int32, _ call: StaticString) throws(SystemError) -> Int32 {
        guard result == -1 else {
            return result
        }

        throw failure(call)
    }

    // Runs `body` until it isn't interrupted by a signal, then returns its
    // result, or throws when it fails with any other errno.
    static func retrying(_ call: StaticString, _ body: () -> Int) throws(SystemError) -> Int {
        while true {
            let result = body()
            guard result == -1 else {
                return result
            }

            let error = failure(call)
            guard error.code == EINTR else {
                throw error
            }
        }
    }

    // Throws `call` failing with EINVAL unless it copied out `expected`
    // bytes: a short copy would leave fields of the value zero, and a zero
    // user ID is root.
    static func checkSize(_ size: Int, is expected: Int, _ call: StaticString) throws(SystemError) {
        guard size == expected else {
            throw failure(call, code: EINVAL)
        }
    }

    // `call` failing with `code`, by default the current errno.
    static func failure(_ call: StaticString, code: Int32 = errno) -> SystemError {
        SystemError(call: call.description, code: code)
    }
}
