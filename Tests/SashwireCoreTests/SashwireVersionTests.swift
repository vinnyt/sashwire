import Testing

@testable import SashwireCore

@Suite("Sashwire version")
struct SashwireVersionTests {
    // The app and CLI compare protocol versions during the handshake.
    // Changing this number is a deliberate, breaking protocol change.
    @Test("first protocol version is 1")
    func firstProtocolVersion() {
        #expect(SashwireVersion.protocolVersion == 1)
    }

    @Test("release version is a development build")
    func releaseVersion() {
        #expect(SashwireVersion.release == "0.4.1-dev")
    }
}
