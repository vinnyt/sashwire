import Foundation
import SashwireAppCore

/// Remembers in Sashwire.app's defaults (`org.vinnyt.sashwire`), under
/// `loginItemOffered`, that the login item was offered.
public struct DefaultsLoginItemMemory: LoginItemMemory {
    private static let offeredKey = "loginItemOffered"

    /// A memory that reads and writes the standard defaults each time.
    public init() {}

    /// The stored value; false when it was never stored.
    public func wasOffered() -> Bool {
        UserDefaults.standard.bool(forKey: Self.offeredKey)
    }

    /// Stores true.
    public func markOffered() {
        UserDefaults.standard.set(true, forKey: Self.offeredKey)
    }
}
