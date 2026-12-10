import Foundation
import Synchronization

/// A terminal program's input in raw mode and its output blocking, as
/// `FileDescriptorStream` needs both.
///
/// `RawMode` makes the input blocking. When the output shares the input's
/// open file, as it does in a terminal, that makes the output blocking
/// too. When the output is another open file that is non-blocking, such as
/// a pipe another program left so, it is made blocking here and put back
/// by `restore()`. An output that was already blocking is never touched.
public final class RawTerminal: Sendable {
    private let rawMode: RawMode
    private let output: Int32

    // The output's flags to put back; nil when it wasn't changed, or once
    // it has been put back.
    private let outputFlags: Mutex<Int32?>

    private init(rawMode: RawMode, output: Int32, outputFlags: Int32?) {
        self.rawMode = rawMode
        self.output = output
        self.outputFlags = Mutex(outputFlags)
    }

    /// Puts the terminal `input` in raw mode and makes `output` blocking.
    /// Throws `ENOTTY` when `input` isn't a terminal. A failure leaves
    /// both as they were.
    public static func enter(input: Int32, output: Int32) throws(SystemError) -> RawTerminal {
        let rawMode = try RawMode.enter(fileDescriptor: input)
        do throws(SystemError) {
            return RawTerminal(
                rawMode: rawMode,
                output: output,
                outputFlags: try makeBlocking(output)
            )
        } catch {
            rawMode.restore()
            throw error
        }
    }

    /// Puts back the output's flags, if they were changed, then the
    /// input's mode. Restoring again does nothing.
    public func restore() {
        if let flags = outputFlags.withLock({ $0.take() }) {
            // Best effort, as RawMode's: a gone terminal can't be restored.
            _ = fcntl(output, F_SETFL, flags)
        }
        rawMode.restore()
    }

    // Clears O_NONBLOCK on `fileDescriptor`, returning the flags it had;
    // nil when it was already blocking, and nothing changed.
    private static func makeBlocking(_ fileDescriptor: Int32) throws(SystemError) -> Int32? {
        let flags = try SystemCall.check(fcntl(fileDescriptor, F_GETFL), "fcntl")
        guard flags & O_NONBLOCK != 0 else {
            return nil
        }

        _ = try SystemCall.check(fcntl(fileDescriptor, F_SETFL, flags & ~O_NONBLOCK), "fcntl")
        return flags
    }
}
