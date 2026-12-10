import Foundation

/// A terminal's size in character cells and, when the terminal reports it,
/// in pixels.
public struct WindowSize: Equatable, Sendable {
    /// Rows of character cells.
    public let rows: Int

    /// Columns of character cells.
    public let columns: Int

    /// The width of the text area in pixels, or 0 when the terminal doesn't
    /// say (SSH sessions often don't).
    public let pixelWidth: Int

    /// The height of the text area in pixels, or 0 when the terminal doesn't
    /// say.
    public let pixelHeight: Int

    /// A size of `rows` by `columns` cells covering `pixelWidth` by
    /// `pixelHeight` pixels.
    public init(rows: Int, columns: Int, pixelWidth: Int, pixelHeight: Int) {
        self.rows = rows
        self.columns = columns
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
    }

    /// The current size of the terminal `fileDescriptor`. Throws `ENOTTY`
    /// when it isn't a terminal.
    public static func read(fileDescriptor: Int32) throws(SystemError) -> WindowSize {
        var size = winsize()
        _ = try SystemCall.check(ioctl(fileDescriptor, TIOCGWINSZ, &size), "ioctl")
        return WindowSize(
            rows: Int(size.ws_row),
            columns: Int(size.ws_col),
            pixelWidth: Int(size.ws_xpixel),
            pixelHeight: Int(size.ws_ypixel)
        )
    }
}
