import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

extension AppSessionTests {
    // `raise` brings a shared window forward, as a click on its pane does
    // before the click. It gets no reply and posts nothing, and acts only
    // under input's gates: for a window the session shares, while remote
    // viewing is on, once setup is finished. Where input would be refused
    // or stop its share, a raise is only ignored.
    @Suite("App session: raise", .timeLimit(.minutes(1)))
    struct Raise {
        // Raises for no window the session shares: none is shared, or
        // another is.
        static let unshared: [[Message]] = [
            [.raise(windowID: 42)], [.show(Rig.pane), .raise(windowID: 43)],
        ]

        // The window is checked, raised and checked again, as before a
        // press. The session goes on, and logs no input.
        @Test("raise of a shared window raises it, posts nothing and sends nothing")
        func raisesSharedWindow() async {
            let rig = Rig(
                [.show(Rig.pane), .raise(windowID: 42)],
                focus: FakeFocus(states: [.notFocused, .focused]))

            await rig.session.run()

            #expect(rig.focus.calls == [.state, .raise, .state])
            #expect(rig.poster.posted.isEmpty)
            #expect(rig.connection.sent == [.hello(.current)])
            #expect(
                rig.log.events == [
                    .started, .sharing(windowID: 42), .stoppedSharing(windowID: 42),
                    .ended(.peerClosed),
                ])
        }

        @Test("raise of a window the session doesn't share is ignored", arguments: unshared)
        func unsharedIgnored(messages: [Message]) async {
            let rig = Rig(messages)

            await rig.session.run()

            #expect(rig.focus.calls.isEmpty)
            #expect(rig.poster.posted.isEmpty)
            #expect(rig.connection.sent == [.hello(.current)])
        }

        // Input here would have been refused with `remoteViewingOff`.
        @Test("raise while remote viewing is off is ignored, and the share goes on")
        func viewingOffIgnored() async {
            let rig = Rig([.show(Rig.pane)], then: .staysOpen)
            async let served: Void = rig.session.run()
            let shares = await Self.sharesAfterRaise(in: rig) {
                rig.settings.set(.disallowed)
            }
            await served

            #expect(shares == 1)
            #expect(rig.focus.calls.isEmpty)
            #expect(rig.poster.posted.isEmpty)
            #expect(rig.connection.sent == [.hello(.current)])
            #expect(
                rig.log.events == [
                    .started, .sharing(windowID: 42), .stoppedSharing(windowID: 42),
                    .ended(.peerClosed),
                ])
        }

        // Input here would have stopped the share with `setupNeeded`, and
        // logged the permission missing.
        @Test("raise while setup is unfinished is ignored, and the share goes on")
        func setupUnfinishedIgnored() async {
            let rig = Rig([.show(Rig.pane)], then: .staysOpen)
            async let served: Void = rig.session.run()
            let shares = await Self.sharesAfterRaise(in: rig) {
                rig.permissions.set(.accessibility, .denied)
            }
            await served

            #expect(shares == 1)
            #expect(rig.focus.calls.isEmpty)
            #expect(rig.poster.posted.isEmpty)
            #expect(rig.connection.sent == [.hello(.current)])
            #expect(
                rig.log.events == [
                    .started, .sharing(windowID: 42), .stoppedSharing(windowID: 42),
                    .ended(.peerClosed),
                ])
        }

        // Once `rig`'s show is served (its session reads a third time),
        // runs `change`, then sends a raise of window 42; once that is
        // served (a fourth read), counts the shares listed, then hangs up.
        static func sharesAfterRaise(in rig: Rig, after change: () -> Void) async -> Int {
            await rig.connection.waitForReceives(3)
            change()
            rig.connection.push(.raise(windowID: 42))
            await rig.connection.waitForReceives(4)
            let shares = await rig.registry.current().count
            rig.connection.hangUp()
            return shares
        }
    }
}
