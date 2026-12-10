import CoreGraphics
import SashwireAppCore

/// How long since the last keyboard or mouse event in this login session,
/// from the window server: real input, and input Sashwire posts for a
/// remote viewer. It reads no events, only their time, so it needs no
/// permission (checked without Input Monitoring, 2026-12-04).
public struct EventSourceIdleTime: IdleTimeReading {
    // `kCGAnyInputEventType`: every bit set.
    private static let anyInputType = UInt32.max

    /// A reader of the window server's combined session state.
    public init() {}

    /// The time since the last input event of any kind. Zero, which never
    /// counts as idle, if CoreGraphics doesn't take "any input".
    public func idleTime() -> Duration {
        guard let anyInput = CGEventType(rawValue: Self.anyInputType) else {
            return .zero
        }

        return .seconds(
            CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput))
    }
}
