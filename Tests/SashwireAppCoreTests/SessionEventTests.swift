import SashwireAppCore
import SashwireCore
import Testing

@Suite("Session log events")
struct SessionEventTests {
    @Test(
        "each event has a fixed description with no text from the peer or other apps",
        arguments: [
            (SessionEvent.started, "session started"),
            (.denied(.wrongTeam("X\u{1B}")), "session denied: wrongTeam"),
            (.sharing(windowID: 42), "sharing window 42"),
            (.stoppedSharing(windowID: 42), "stopped sharing window 42"),
            (.windowNotPutBack(windowID: 42), "window 42 not put back"),
            (.windowKeptSize(windowID: 42), "window 42 keeps its size"),
            (.windowNotSentBack(windowID: 42), "window 42 not sent back"),
            (.ended(.versionMismatch(peer: 2)), "session ended: versionMismatch 2"),
            (.ended(.peerClosed), "session ended: peerClosed"),
            (.ended(.protocolError), "session ended: protocolError"),
            (.ended(.ioError), "session ended: ioError"),
            (.ended(.cancelled), "session ended: cancelled"),
            (.permissionMissing(.screenRecording), "permission missing: screenRecording"),
            (.permissionMissing(.accessibility), "permission missing: accessibility"),
            (.socketHeldByOtherProgram, "socket held by another program"),
            (.socketSetupFailed, "socket setup failed"),
            (.acceptFailed, "accept failed"),
            (.installLocationUnknown, "install location unknown"),
        ]
    )
    func descriptions(event: SessionEvent, text: String) {
        #expect(event.description == text)
    }

    @Test(
        "a denial is logged by its case name only",
        arguments: [
            (PeerDenial.otherUser(uid: 501), "otherUser"),
            (.unsigned, "unsigned"),
            (.wrongTeam(nil), "wrongTeam"),
            (.wrongIdentifier("evil\u{1B}[2J"), "wrongIdentifier"),
            (.invalidSignature, "invalidSignature"),
            (.notHardened, "notHardened"),
            (.notInSSHSession, "notInSSHSession"),
            (.unverifiable, "unverifiable"),
        ]
    )
    func denials(denial: PeerDenial, name: String) {
        #expect(SessionEvent.denied(denial).description == "session denied: \(name)")
    }
}
