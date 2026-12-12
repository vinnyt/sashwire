import Testing

@testable import SashwireCore

@Suite("Sashwire version")
struct SashwireVersionTests {
    // The app and CLI compare protocol versions during the handshake.
    // Changing this number is a deliberate, breaking protocol change.
    @Test("the protocol version is 2")
    func protocolVersion() {
        #expect(SashwireVersion.protocolVersion == 2)
    }

    @Test("release version is the one being released")
    func releaseVersion() {
        #expect(SashwireVersion.release == "1.1.1-dev")
    }
}
