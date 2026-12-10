import Foundation
import Testing

@testable import SashwirePOSIX

@Suite("Raw mode", .timeLimit(.minutes(1)))
struct RawModeTests {
    // The line-discipline features raw mode turns off.
    private static let lineEditing = tcflag_t(ICANON | ECHO | ISIG | IEXTEN)
    private static let inputTranslation = tcflag_t(ICRNL | IXON)
    private static let outputProcessing = tcflag_t(OPOST)

    @Test("raw mode turns off line editing, echo, signal keys and output processing")
    func rawModeClearsLineDiscipline() throws {
        let pty = try makePseudoTerminal()
        defer {
            close(pty.controller)
            close(pty.terminal)
        }
        var cooked = try TerminalSettings(of: pty.terminal)
        try #require(cooked.localFlags & Self.lineEditing == Self.lineEditing)
        try #require(cooked.inputFlags & Self.inputTranslation == Self.inputTranslation)
        try #require(cooked.outputFlags & Self.outputProcessing == Self.outputProcessing)
        cooked[control: VMIN] = 0
        cooked[control: VTIME] = 5
        try cooked.apply(to: pty.terminal)

        let mode = try RawMode.enter(fileDescriptor: pty.terminal)
        defer { mode.restore() }

        let raw = try TerminalSettings(of: pty.terminal)
        #expect(raw.localFlags & Self.lineEditing == 0)
        #expect(raw.inputFlags & Self.inputTranslation == 0)
        #expect(raw.outputFlags & Self.outputProcessing == 0)
        #expect(raw[control: VMIN] == 1)
        #expect(raw[control: VTIME] == 0)
    }

    @Test("restore puts back exactly the settings raw mode replaced")
    func restoreIsExact() throws {
        let pty = try makePseudoTerminal()
        defer {
            close(pty.controller)
            close(pty.terminal)
        }
        var changed = try TerminalSettings(of: pty.terminal)
        changed[control: VMIN] = 0
        changed[control: VTIME] = 5
        try changed.apply(to: pty.terminal)
        let original = try TerminalSettings(of: pty.terminal)

        let mode = try RawMode.enter(fileDescriptor: pty.terminal)
        mode.restore()

        var restored = try TerminalSettings(of: pty.terminal)
        // Turning canonical mode back on sets PENDIN, the kernel's note to
        // retype pending input at the next read. It is state, not a setting.
        restored.localFlags &= ~tcflag_t(PENDIN)
        #expect(restored == original)
    }

    @Test("restoring a second time changes nothing")
    func restoreTwiceIsHarmless() throws {
        let pty = try makePseudoTerminal()
        defer {
            close(pty.controller)
            close(pty.terminal)
        }
        let mode = try RawMode.enter(fileDescriptor: pty.terminal)
        mode.restore()
        var changed = try TerminalSettings(of: pty.terminal)
        changed.localFlags &= ~tcflag_t(ECHO)
        try changed.apply(to: pty.terminal)
        try setNonBlocking(pty.terminal)
        let settings = try TerminalSettings(of: pty.terminal)
        let flags = try statusFlags(of: pty.terminal)

        mode.restore()

        #expect(try TerminalSettings(of: pty.terminal) == settings)
        #expect(try statusFlags(of: pty.terminal) == flags)
    }

    @Test("input typed before restore is still there after it: nothing is flushed")
    func restoreKeepsPendingInput() throws {
        let pty = try makePseudoTerminal()
        defer {
            close(pty.controller)
            close(pty.terminal)
        }
        let mode = try RawMode.enter(fileDescriptor: pty.terminal)
        let typed = Array("abc\n".utf8)
        try #require(write(pty.controller, typed, typed.count) == typed.count)
        try #require(becomesReadable(pty.terminal))

        mode.restore()

        try #require(becomesReadable(pty.terminal))
        var buffer = [UInt8](repeating: 0, count: 64)
        let received = read(pty.terminal, &buffer, buffer.count)
        #expect(Array(buffer.prefix(max(received, 0))) == typed)
    }

    @Test("raw mode needs a terminal: a pipe throws ENOTTY")
    func rawModeNeedsTTY() throws {
        let (readEnd, writeEnd) = try makePipe()
        defer {
            close(readEnd)
            close(writeEnd)
        }

        #expect(throws: SystemError(call: "tcgetattr", code: ENOTTY)) {
            try RawMode.enter(fileDescriptor: readEnd)
        }
    }

    @Test("raw mode makes a non-blocking terminal blocking")
    func enterClearsNonBlocking() throws {
        let pty = try makePseudoTerminal()
        defer {
            close(pty.controller)
            close(pty.terminal)
        }
        try setNonBlocking(pty.terminal)

        let mode = try RawMode.enter(fileDescriptor: pty.terminal)
        defer { mode.restore() }

        #expect(try statusFlags(of: pty.terminal) & O_NONBLOCK == 0)
    }

    @Test("restore puts back the file status flags raw mode replaced")
    func restorePutsFlagsBack() throws {
        let pty = try makePseudoTerminal()
        defer {
            close(pty.controller)
            close(pty.terminal)
        }
        try setNonBlocking(pty.terminal)
        let original = try statusFlags(of: pty.terminal)

        let mode = try RawMode.enter(fileDescriptor: pty.terminal)
        mode.restore()

        #expect(try statusFlags(of: pty.terminal) == original)
    }
}
