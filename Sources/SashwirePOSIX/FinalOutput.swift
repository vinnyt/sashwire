import Foundation

/// Writes the text a command prints as it ends, such as its output or its
/// error message, without ever stopping the process.
///
/// `FileHandle.write(_:)` raises an Objective-C exception when a write
/// fails, which aborts the process with a crash report. Once an SSH
/// connection drops, every write to its terminal fails with `EIO`, so
/// printing why a show ended to the dead terminal would crash. Here a
/// failed write is only reported back.
public enum FinalOutput {
    /// How a write went.
    public enum Delivery: Equatable, Sendable {
        /// Every byte was written, or there was nothing to write.
        case written

        /// Nobody is left to read the text: the terminal hung up (`EIO`,
        /// as when the SSH connection dropped), or the pipe's reader
        /// closed (`EPIPE`; with SIGPIPE at its default action the process
        /// ends before the write returns, as for any command).
        case readerGone

        /// The descriptor is non-blocking and wasn't ready for more
        /// (`EAGAIN`).
        case notReady

        /// Writing failed for another reason, as on a full disk: the text
        /// is incomplete.
        case failed(SystemError)
    }

    // The errors that mean the reader has gone.
    private static let readerGoneCodes: Set<Int32> = [EIO, EPIPE]

    /// Writes all of `text` to `fileDescriptor`, which stays open. Empty
    /// text writes nothing.
    @discardableResult
    public static func write(_ text: String, to fileDescriptor: Int32) async -> Delivery {
        guard !text.isEmpty else {
            return .written
        }

        let stream = FileDescriptorStream(fileDescriptor: fileDescriptor, ownership: .borrowed)
        do throws(SystemError) {
            try await stream.write([Data(text.utf8)])
        } catch {
            return delivery(failingWith: error)
        }
        return .written
    }

    // How a write that failed with `error` went.
    private static func delivery(failingWith error: SystemError) -> Delivery {
        if readerGoneCodes.contains(error.code) {
            return .readerGone
        }

        return error.code == EAGAIN ? .notReady : .failed(error)
    }
}
