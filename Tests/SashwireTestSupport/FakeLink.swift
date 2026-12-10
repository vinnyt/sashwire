import SashwireCLI
import SashwirePOSIX

/// The CLI's `ServerLink` fake: a `FakeConnection`, whose peer here is
/// Sashwire.app. The two seams have the same calls and contract, so one
/// scripted peer serves both sides.
public typealias FakeLink = FakeConnection

extension FakeConnection: ServerLink {}

extension FakeConnection.Incoming {
    /// Reading fails the way a socket does once its peer is gone:
    /// `SystemError` from `read` with `code`, such as `ECONNRESET`.
    public static func socketFailure(_ code: Int32) -> Self {
        .failure(SystemError(call: "read", code: code))
    }
}
