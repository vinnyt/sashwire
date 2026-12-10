import SashwireAppCore
import Synchronization

/// An `InstalledAppScanning` that finds fixed bundles. It counts the
/// scans, and can hold them at a gate.
public final class FakeAppScanner: InstalledAppScanning {
    private let scan: [ScannedBundle]
    private let gate: Gate
    private let calls = Mutex(0)

    /// A scanner that finds `bundles` on every scan, each once it has
    /// passed `gate`.
    public init(_ bundles: [ScannedBundle], gate: Gate = Gate(.open)) {
        scan = bundles
        self.gate = gate
    }

    /// How many times `bundles()` was called.
    public var callCount: Int {
        calls.withLock { $0 }
    }

    /// The bundles, once past the gate.
    public func bundles() async -> [ScannedBundle] {
        calls.withLock { $0 += 1 }
        await gate.pass()
        return scan
    }
}
