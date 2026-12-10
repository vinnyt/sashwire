import Foundation
import Testing

@testable import SashwirePOSIX

@Suite("Final output", .timeLimit(.minutes(1)))
struct FinalOutputTests {
    @Test("the text reaches the descriptor in full")
    func writesText() async throws {
        let (readEnd, writeEnd) = try makePipe()
        defer {
            close(readEnd)
            close(writeEnd)
        }
        let text = "42\tSafari\tGitHub — ✓\n"

        let delivery = await FinalOutput.write(text, to: writeEnd)

        #expect(delivery == .written)
        #expect(pendingPipeBytes(readEnd) == Data(text.utf8))
    }

    @Test("empty text writes nothing, not even to a descriptor that would fail")
    func emptyTextWritesNothing() async {
        #expect(await FinalOutput.write("", to: -1) == .written)
    }

    @Test("a terminal whose other end hung up is a reader gone, not a crash")
    func hungUpTerminalIsReaderGone() async throws {
        let (controller, terminal) = try makePseudoTerminal()
        defer { close(terminal) }
        close(controller)
        try waitForHangUp(of: terminal)

        #expect(
            await FinalOutput.write("sashwire: lost the terminal.\n", to: terminal) == .readerGone)
    }

    @Test("a pipe whose reader closed is a reader gone, when SIGPIPE is ignored")
    func closedPipeIsReaderGone() async {
        // In a child process: it changes SIGPIPE's disposition, which is
        // per process.
        await #expect(processExitsWith: .success) {
            signal(SIGPIPE, SIG_IGN)
            var ends: [Int32] = [-1, -1]
            guard pipe(&ends) == 0 else {
                exit(EXIT_FAILURE)
            }

            close(ends[0])
            let delivery = await FinalOutput.write("42\tSafari\tGitHub\n", to: ends[1])
            exit(delivery == .readerGone ? EXIT_SUCCESS : EXIT_FAILURE)
        }
    }

    @Test("a non-blocking pipe that is full is not ready")
    func fullNonBlockingPipeIsNotReady() async throws {
        let (readEnd, writeEnd) = try makePipe()
        defer {
            close(readEnd)
            close(writeEnd)
        }
        try setNonBlocking(writeEnd)
        let chunk = [UInt8](repeating: 0x2E, count: 4096)
        // A pipe holds at most 64 KiB, so this ends after a few writes.
        while write(writeEnd, chunk, chunk.count) > 0 {}
        try #require(errno == EAGAIN)

        #expect(await FinalOutput.write("42\tSafari\tGitHub\n", to: writeEnd) == .notReady)
    }

    @Test("other failures are reported")
    func otherFailureReported() async {
        let delivery = await FinalOutput.write("text", to: -1)

        #expect(delivery == .failed(SystemError(call: "write", code: EBADF)))
    }

    // The bytes waiting in the pipe `readEnd`, read without blocking.
    private func pendingPipeBytes(_ readEnd: Int32) -> Data {
        var received = Data()
        var buffer = [UInt8](repeating: 0, count: 256)
        while isReadable(readEnd) {
            let count = read(readEnd, &buffer, buffer.count)
            guard count > 0 else {
                break
            }

            received.append(contentsOf: buffer[..<count])
        }
        return received
    }
}
