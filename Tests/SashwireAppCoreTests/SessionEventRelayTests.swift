import SashwireAppCore
import SashwireTestSupport
import Testing

// The log sessions write to in Sashwire.app: every event is logged, and a
// missing permission also raises setup.
@Suite("Session event relay")
struct SessionEventRelayTests {
    static let events: [SessionEvent] = [
        .started, .permissionMissing(.screenRecording), .ended(.peerClosed),
    ]

    @Test("every event is logged, in order")
    func forwardsEveryEvent() {
        let log = RecordingLog()
        let relay = SessionEventRelay(log: log) { _ in }

        for event in Self.events {
            relay.record(event)
        }

        #expect(log.events == Self.events)
    }

    @Test("only a missing permission raises setup, for that permission")
    func raisesSetupOnlyForMissing() {
        let raised = WaitableList<PermissionKind>()
        let relay = SessionEventRelay(log: RecordingLog()) { kind in raised.append(kind) }

        for event in Self.events + [.permissionMissing(.accessibility)] {
            relay.record(event)
        }

        #expect(raised.elements == [.screenRecording, .accessibility])
    }

    @Test("the event is logged before setup is raised")
    func logsBeforeRaising() {
        let log = RecordingLog()
        let loggedWhenRaised = WaitableList<[SessionEvent]>()
        let relay = SessionEventRelay(log: log) { _ in loggedWhenRaised.append(log.events) }

        relay.record(.permissionMissing(.screenRecording))

        #expect(loggedWhenRaised.elements == [[.permissionMissing(.screenRecording)]])
    }
}
