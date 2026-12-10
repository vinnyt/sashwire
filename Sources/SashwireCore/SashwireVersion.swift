/// Version numbers shared by Sashwire.app and the `sashwire` CLI.
public enum SashwireVersion {
    /// Wire-protocol version checked in the handshake. Bump only for a
    /// breaking protocol change; the CLI and app refuse a mismatch.
    public static let protocolVersion: UInt16 = 1

    /// Release version shown to people (semantic versioning).
    public static let release = "0.4.1-dev"
}
