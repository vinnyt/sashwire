import IOKit.pwr_mgt
import SashwireAppCore
import Synchronization

/// Keeps the display from sleeping with an IOKit power assertion, which
/// `pmset -g assertions` lists as "Sashwire is sharing a window".
public final class PowerAssertionBlocker: DisplaySleepBlocking {
    private static let assertionName = "Sashwire is sharing a window"

    // The assertion `block()` created, until `unblock()` releases it.
    private let assertion = Mutex<IOPMAssertionID?>(nil)

    /// A blocker holding no assertion.
    public init() {}

    /// Creates a display-sleep assertion, unless one is held already.
    /// False when IOKit refused.
    public func block() -> Bool {
        assertion.withLock { assertion in
            guard assertion == nil else {
                return true
            }

            var assertionID = IOPMAssertionID(0)
            let result = IOPMAssertionCreateWithName(
                kIOPMAssertPreventUserIdleDisplaySleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                Self.assertionName as CFString,
                &assertionID)
            guard result == kIOReturnSuccess else {
                return false
            }

            assertion = assertionID
            return true
        }
    }

    /// Releases the held assertion, if any.
    public func unblock() {
        assertion.withLock { assertion in
            guard let assertionID = assertion else {
                return
            }

            IOPMAssertionRelease(assertionID)
            assertion = nil
        }
    }
}
