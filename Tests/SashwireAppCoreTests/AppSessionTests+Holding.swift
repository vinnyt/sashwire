import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

extension AppSessionTests {
    // A refused peer is told why, then held open, unread, before it is
    // closed: the CLI reads who is at the app's end once the hello is in,
    // and macOS can't name the process at an end that has closed. The hold
    // ends early when the peer hangs up, and at most `HeldRefusals.limit`
    // peers are held at once.
    @Suite("App session: holding a refused peer", .timeLimit(.minutes(1)))
    struct Holding {
        static let reason = ErrorReply(
            code: .notAllowed, message: PeerDenial.notInSSHSession.message)

        // A session that refuses a CLI outside SSH that stays connected,
        // with `sleeper` and `holds`.
        static func refused(
            _ sleeper: FakePollSleeper, holds: HeldRefusals = HeldRefusals()
        ) -> Rig {
            Rig(
                [.listRequest(1)], then: .staysOpen, verifier: .facts(AppSessionTests.localFacts),
                sleeper: sleeper, heldRefusals: holds)
        }

        @Test("a refused peer stays connected, unread, for 5 seconds after its reason")
        func refusedPeerHeld() async {
            let sleeper = FakePollSleeper(.stepped)
            let rig = Self.refused(sleeper)
            async let running: Void = rig.session.run()

            await sleeper.waitForParks(1)
            #expect(rig.connection.sent == [.hello(.current), .error(Self.reason)])
            #expect(rig.connection.closeCount == 0)
            #expect(sleeper.recorded == [.seconds(5)])

            sleeper.advance()
            await running
            #expect(rig.connection.closeCount == 1)
            #expect(rig.connection.receiveCount == 0)
        }

        @Test("a refused peer is closed at once when its session is cancelled")
        func refusedPeerCancelled() async {
            let sleeper = FakePollSleeper(.stepped)
            let rig = Self.refused(sleeper)
            let running = Task { await rig.session.run() }

            await sleeper.waitForParks(1)
            running.cancel()
            await running.value

            #expect(rig.connection.closeCount == 1)
            #expect(rig.connection.receiveCount == 0)
        }

        @Test("a refused peer that hangs up is closed then, unread")
        func hangUpEndsHold() async {
            let sleeper = FakePollSleeper(.stepped)
            let rig = Self.refused(sleeper)
            async let running: Void = rig.session.run()
            await sleeper.waitForParks(1)

            rig.connection.hangUp()

            await running
            #expect(rig.connection.closeCount == 1)
            #expect(rig.connection.receiveCount == 0)
        }

        // Eight refused peers wait out their holds; the ninth is told why,
        // then closed without one.
        @Test("a refused peer is closed at once while 8 others are held")
        func ninthClosedAtOnce() async {
            let sleeper = FakePollSleeper(.stepped)
            let holds = HeldRefusals()
            let held = (0..<8).map { _ in Self.refused(sleeper, holds: holds) }
            let running = held.map { rig in Task { await rig.session.run() } }
            await sleeper.waitForParks(8)

            let ninth = Self.refused(sleeper, holds: holds)
            await ninth.session.run()

            #expect(ninth.connection.sent == [.hello(.current), .error(Self.reason)])
            #expect(ninth.connection.closeCount == 1)
            #expect(sleeper.recorded.count == 8)
            // Cancelling ends each hold, whatever else does.
            for task in running {
                task.cancel()
                await task.value
            }
        }

        @Test("a hold's place is given back when it ends")
        func placeGivenBack() async {
            let holds = HeldRefusals(limit: 1)
            await Self.refused(FakePollSleeper(.immediate), holds: holds).session.run()
            let sleeper = FakePollSleeper(.stepped)
            let next = Self.refused(sleeper, holds: holds)
            async let running: Void = next.session.run()

            await sleeper.waitForParks(1)
            #expect(next.connection.closeCount == 0)

            sleeper.advance()
            await running
        }

        // Cancelling a session, as in `ninthClosedAtOnce`, frees its hold's
        // place: the next refused peer is held, not closed at once.
        @Test("a cancelled hold gives its place back")
        func cancelledPlaceGivenBack() async {
            let holds = HeldRefusals(limit: 1)
            let first = FakePollSleeper(.stepped)
            let rig = Self.refused(first, holds: holds)
            let running = Task { await rig.session.run() }
            await first.waitForParks(1)
            running.cancel()
            await running.value

            let next = FakePollSleeper(.immediate)
            await Self.refused(next, holds: holds).session.run()

            #expect(next.recorded == [.seconds(5)])
        }
    }
}
