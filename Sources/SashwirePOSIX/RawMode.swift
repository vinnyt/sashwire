import Foundation
import Synchronization

/// A terminal in raw mode: each byte typed reaches the program at once,
/// unechoed and untranslated, with no line editing or signal keys, and
/// output goes out exactly as written.
///
/// Entering raw mode also makes the descriptor blocking, as
/// `FileDescriptorStream` needs: a terminal another program left
/// non-blocking would make reads fail with `EAGAIN`. `restore()` puts back
/// both the settings and the file status flags. Every change applies at
/// once (`TCSANOW`), so none waits for output to drain or throws away input
/// already typed.
public final class RawMode: Sendable {
    // What `enter` replaced.
    private struct Original {
        let settings: termios
        let flags: Int32
    }

    private let fileDescriptor: Int32

    // What `enter` replaced, until `restore()` puts it back.
    private let original: Mutex<Original?>

    private init(fileDescriptor: Int32, original: Original) {
        self.fileDescriptor = fileDescriptor
        self.original = Mutex(original)
    }

    /// Switches the terminal `fileDescriptor` to raw mode: `cfmakeraw`, so
    /// a read returns as soon as one byte is there (`VMIN` 1, `VTIME` 0),
    /// and blocking reads and writes. Throws `ENOTTY` when it isn't a
    /// terminal; a failure leaves the terminal as it was.
    public static func enter(fileDescriptor: Int32) throws(SystemError) -> RawMode {
        var settings = termios()
        _ = try SystemCall.check(tcgetattr(fileDescriptor, &settings), "tcgetattr")
        let flags = try SystemCall.check(fcntl(fileDescriptor, F_GETFL), "fcntl")
        let mode = RawMode(
            fileDescriptor: fileDescriptor,
            original: Original(settings: settings, flags: flags)
        )

        // cfmakeraw also sets VMIN 1 and VTIME 0.
        var raw = settings
        cfmakeraw(&raw)
        do throws(SystemError) {
            _ = try SystemCall.check(tcsetattr(fileDescriptor, TCSANOW, &raw), "tcsetattr")
            _ = try SystemCall.check(fcntl(fileDescriptor, F_SETFL, flags & ~O_NONBLOCK), "fcntl")
        } catch {
            mode.restore()
            throw error
        }
        return mode
    }

    /// Puts back the settings and file status flags raw mode replaced.
    /// Restoring again does nothing. Best effort: a terminal that has gone
    /// can't be restored, and nothing is left to do then.
    public func restore() {
        guard let original = original.withLock({ $0.take() }) else {
            return
        }

        var settings = original.settings
        _ = tcsetattr(fileDescriptor, TCSANOW, &settings)
        _ = fcntl(fileDescriptor, F_SETFL, original.flags)
    }
}
