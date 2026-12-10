import Foundation
import Testing

@testable import SashwirePOSIX

// Socket files left behind, as by a listener that crashed.
enum StaleSocket {
    // Binds a Unix socket at `path` and closes it without removing the
    // file, so nothing listens there and connecting is refused.
    static func make(at path: String) throws {
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        try #require(descriptor >= 0)
        defer { close(descriptor) }

        let bound = UnixSocket.withAddress(of: path) { address, length in
            bind(descriptor, address, length)
        }
        try #require(bound == 0, "bind \(path): errno \(errno)")
    }
}
