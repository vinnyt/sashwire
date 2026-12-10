import SashwireCore
import Testing

@testable import SashwireAppCore

// The registry lists a share before its session installs it, so a stop
// from the menu may come before or after the install. These cover each
// order.
@Suite("Share stop slot")
struct ShareStopSlotTests {
    static let stopped = SessionReplies.stoppedAtMac
    static let viewingOff = SessionReplies.remoteViewingOff

    @Test("a stop after the install takes the share by its ID")
    func stopAfterInstall() {
        let slot = ShareStopSlot()

        #expect(slot.installed(7) == nil)
        #expect(slot.stop(with: Self.stopped) == 7)
    }

    @Test("a stop before the install is kept, and the install hands it over")
    func stopBeforeInstall() {
        let slot = ShareStopSlot()

        #expect(slot.stop(with: Self.stopped) == nil)
        #expect(slot.installed(7) == Self.stopped)
    }

    // Only the install acts on a stop that came first, so the share gets
    // one reply.
    @Test("stops before the install keep the first; stops after it leave it to the install")
    func firstEarlyStopWins() {
        let slot = ShareStopSlot()

        #expect(slot.stop(with: Self.stopped) == nil)
        #expect(slot.stop(with: Self.viewingOff) == nil)
        #expect(slot.installed(7) == Self.stopped)
        #expect(slot.stop(with: Self.viewingOff) == nil)
    }
}
