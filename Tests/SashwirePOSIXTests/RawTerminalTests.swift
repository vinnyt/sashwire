import Foundation
import Testing

@testable import SashwirePOSIX

@Suite("Raw terminal", .timeLimit(.minutes(1)))
struct RawTerminalTests {
    // A pseudo-terminal for input and a pipe for output, closed by
    // `close()`.
    private struct Ends {
        let controller: Int32
        let terminal: Int32
        let readEnd: Int32
        let writeEnd: Int32

        init() throws {
            (controller, terminal) = try makePseudoTerminal()
            (readEnd, writeEnd) = try makePipe()
        }

        func close() {
            for descriptor in [controller, terminal, readEnd, writeEnd] {
                Darwin.close(descriptor)
            }
        }
    }

    @Test("the input enters raw mode")
    func inputEntersRawMode() throws {
        let ends = try Ends()
        defer { ends.close() }

        let mode = try RawTerminal.enter(input: ends.terminal, output: ends.writeEnd)
        defer { mode.restore() }

        #expect(try TerminalSettings(of: ends.terminal).localFlags & tcflag_t(ICANON | ECHO) == 0)
    }

    @Test("a non-blocking output that isn't the input is made blocking")
    func separateOutputMadeBlocking() throws {
        let ends = try Ends()
        defer { ends.close() }
        try setNonBlocking(ends.writeEnd)

        let mode = try RawTerminal.enter(input: ends.terminal, output: ends.writeEnd)
        defer { mode.restore() }

        #expect(try statusFlags(of: ends.writeEnd) & O_NONBLOCK == 0)
    }

    @Test("restore puts back the input's settings and the output's flags")
    func restorePutsBothBack() throws {
        let ends = try Ends()
        defer { ends.close() }
        try setNonBlocking(ends.terminal)
        try setNonBlocking(ends.writeEnd)
        let settings = try TerminalSettings(of: ends.terminal)
        let inputFlags = try statusFlags(of: ends.terminal)
        let outputFlags = try statusFlags(of: ends.writeEnd)

        let mode = try RawTerminal.enter(input: ends.terminal, output: ends.writeEnd)
        mode.restore()

        var restored = try TerminalSettings(of: ends.terminal)
        // PENDIN is the kernel's note to retype pending input, not a setting.
        restored.localFlags &= ~tcflag_t(PENDIN)
        #expect(restored == settings)
        #expect(try statusFlags(of: ends.terminal) == inputFlags)
        #expect(try statusFlags(of: ends.writeEnd) == outputFlags)
    }

    @Test("an output sharing the input's open file ends non-blocking again, as it was")
    func sharedOutputRestored() throws {
        let ends = try Ends()
        defer { ends.close() }
        // A duplicate shares the open file, and with it O_NONBLOCK.
        let output = dup(ends.terminal)
        try #require(output >= 0)
        defer { close(output) }
        try setNonBlocking(ends.terminal)

        let mode = try RawTerminal.enter(input: ends.terminal, output: output)
        #expect(try statusFlags(of: output) & O_NONBLOCK == 0)
        mode.restore()

        #expect(try statusFlags(of: output) & O_NONBLOCK != 0)
    }

    @Test("a blocking output is left as it is")
    func blockingOutputUntouched() throws {
        let ends = try Ends()
        defer { ends.close() }
        let flags = try statusFlags(of: ends.writeEnd)

        let mode = try RawTerminal.enter(input: ends.terminal, output: ends.writeEnd)
        // Another program makes the output non-blocking while we run; ours
        // wasn't the change, so restore leaves it.
        try setNonBlocking(ends.writeEnd)
        mode.restore()

        #expect(try statusFlags(of: ends.writeEnd) == flags | O_NONBLOCK)
    }

    @Test("an output that can't be read leaves the input as it was")
    func badOutputRestoresInput() throws {
        let ends = try Ends()
        defer { ends.close() }
        let settings = try TerminalSettings(of: ends.terminal)

        #expect(throws: SystemError(call: "fcntl", code: EBADF)) {
            try RawTerminal.enter(input: ends.terminal, output: -1)
        }

        var restored = try TerminalSettings(of: ends.terminal)
        restored.localFlags &= ~tcflag_t(PENDIN)
        #expect(restored == settings)
    }

    @Test("an input that isn't a terminal throws ENOTTY and leaves the output alone")
    func inputNeedsTerminal() throws {
        let ends = try Ends()
        defer { ends.close() }
        try setNonBlocking(ends.writeEnd)
        let flags = try statusFlags(of: ends.writeEnd)

        #expect(throws: SystemError(call: "tcgetattr", code: ENOTTY)) {
            try RawTerminal.enter(input: ends.readEnd, output: ends.writeEnd)
        }

        #expect(try statusFlags(of: ends.writeEnd) == flags)
    }

    @Test("restoring a second time changes nothing")
    func restoreTwiceIsHarmless() throws {
        let ends = try Ends()
        defer { ends.close() }
        try setNonBlocking(ends.writeEnd)
        let mode = try RawTerminal.enter(input: ends.terminal, output: ends.writeEnd)
        mode.restore()
        // Blocking again, by someone else's hand.
        let blocking = try statusFlags(of: ends.writeEnd) & ~O_NONBLOCK
        try #require(fcntl(ends.writeEnd, F_SETFL, blocking) == 0)

        mode.restore()

        #expect(try statusFlags(of: ends.writeEnd) == blocking)
    }
}
