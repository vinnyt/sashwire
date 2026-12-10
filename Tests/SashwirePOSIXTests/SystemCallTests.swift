import Foundation
import Testing

@testable import SashwirePOSIX

@Suite("System calls", .timeLimit(.minutes(1)))
struct SystemCallTests {
    @Test("a call interrupted by a signal is repeated until it finishes")
    func retriesEINTR() throws {
        var calls = 0
        let result = try SystemCall.retrying("x") {
            calls += 1
            guard calls > 2 else {
                errno = EINTR
                return -1
            }

            return 5
        }

        #expect(result == 5)
        #expect(calls == 3)
    }

    @Test("a call failing for another reason throws at once")
    func retryingThrowsOtherErrors() {
        var calls = 0
        #expect(throws: SystemError(call: "x", code: EIO)) {
            try SystemCall.retrying("x") {
                calls += 1
                errno = EIO
                return -1
            }
        }
        #expect(calls == 1)
    }

    @Test("a failed result throws the call's name and errno")
    func checkThrowsWithErrno() {
        #expect(throws: SystemError(call: "x", code: EBADF)) {
            errno = EBADF
            return try SystemCall.check(-1, "x")
        }
    }

    @Test("a successful result is returned")
    func checkReturnsResult() throws {
        #expect(try SystemCall.check(3, "x") == 3)
    }

    @Test("a call that copied out the whole value passes the size check")
    func checkSizeAcceptsWholeValue() throws {
        try SystemCall.checkSize(4, is: 4, "x")
    }

    @Test(
        "a call that copied out more or less than the whole value throws EINVAL",
        arguments: [0, 3, 5]
    )
    func checkSizeRejectsOtherSizes(size: Int) {
        #expect(throws: SystemError(call: "x", code: EINVAL)) {
            try SystemCall.checkSize(size, is: 4, "x")
        }
    }
}
