import Foundation
import Testing

@testable import SashwirePOSIX

@Suite("Window size", .timeLimit(.minutes(1)))
struct WindowSizeTests {
    @Test("the size is read in cells and pixels")
    func readsWindowSize() throws {
        let size = winsize(ws_row: 24, ws_col: 80, ws_xpixel: 800, ws_ypixel: 480)
        let pty = try makePseudoTerminal(size: size)
        defer {
            close(pty.controller)
            close(pty.terminal)
        }

        let read = try WindowSize.read(fileDescriptor: pty.terminal)

        #expect(read == WindowSize(rows: 24, columns: 80, pixelWidth: 800, pixelHeight: 480))
    }

    @Test("a terminal that reports no pixel size reads as zero pixels")
    func zeroPixelsReported() throws {
        let size = winsize(ws_row: 24, ws_col: 80, ws_xpixel: 0, ws_ypixel: 0)
        let pty = try makePseudoTerminal(size: size)
        defer {
            close(pty.controller)
            close(pty.terminal)
        }

        let read = try WindowSize.read(fileDescriptor: pty.terminal)

        #expect(read == WindowSize(rows: 24, columns: 80, pixelWidth: 0, pixelHeight: 0))
    }

    @Test("the size needs a terminal: a pipe throws ENOTTY")
    func windowSizeNeedsTTY() throws {
        let (readEnd, writeEnd) = try makePipe()
        defer {
            close(readEnd)
            close(writeEnd)
        }

        #expect(throws: SystemError(call: "ioctl", code: ENOTTY)) {
            try WindowSize.read(fileDescriptor: readEnd)
        }
    }
}
