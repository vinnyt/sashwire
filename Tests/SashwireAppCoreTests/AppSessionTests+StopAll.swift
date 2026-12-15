import SashwireCore
import SashwireTestSupport
import Synchronization
import Testing

@testable import SashwireAppCore

extension AppSessionTests {
    // The menu stops every share from outside its session
    // (`ShareRegistry.stopAll(_:)`): each share releases its input, then
    // stops; its CLI is told why, and the session goes on. A share is
    // installed once the session has handled a request after its `show`,
    // so each test waits for that (a list reply, or input posted) before
    // stopping, except the ones that stop a share before it is installed.
    // Uses `Input`'s points and presses.
    @Suite("App session: stopping from the menu", .timeLimit(.minutes(1)))
    struct StopAll {
        // What the CLI is told about window 42's share.
        static let stoppedAtMac = Message.error(SessionReplies.stoppedAtMac.keyed(.window(42)))

        static let windowClosed = Message.error(SessionReplies.windowClosed.keyed(.window(42)))

        static let remoteViewingOff = Message.error(
            SessionReplies.remoteViewingOff.keyed(.window(42)))

        // What the session lists: window 42.
        static let listReply = Message.listReply(
            1,
            CatalogFilter.apps(from: [Fixtures.w42], excludingBundleID: Fixtures.ownBundleID))

        // The held key and button are released before the capture stops:
        // the stream's stop sees them posted. Nothing is posted after.
        @Test("a share stopped from the menu releases its input before the capture stops")
        func releasesBeforeStop() async throws {
            let rig = Rig(
                [.show(Rig.pane), .input(Fixtures.keyDown(0, "a")), Input.press()],
                then: .staysOpen)
            async let served: Void = rig.session.run()
            await rig.poster.waitForPosts(3)
            let postedAtStop = WaitableList<[PostedInput]>()
            try rig.firstStart().stream.onStop { [poster = rig.poster] in
                postedAtStop.append(poster.posted)
            }

            await rig.registry.stopAll(.stoppedAtMac)

            let held = [
                Fixtures.postedKey(.down, 0, "a"), Fixtures.postedMove(to: Input.middle),
                Fixtures.postedMouse(.down, .left, at: Input.middle, clickCount: 1),
            ]
            let released = [
                Fixtures.postedMouse(.up, .left, at: Input.middle, clickCount: 1),
                Fixtures.postedKey(.up, 0),
            ]
            #expect(postedAtStop.elements == [held + released])
            #expect(try rig.firstStart().stream.stopCount == 1)
            #expect(await rig.registry.current().isEmpty)
            #expect(rig.connection.sent.last == Self.stoppedAtMac)
            rig.connection.hangUp()
            await served
            #expect(rig.poster.posted == held + released)
            #expect(try rig.firstStart().stream.stopCount == 1)
            #expect(
                rig.log.events == [
                    .started, .sharing(windowID: 42), .stoppedSharing(windowID: 42),
                    .ended(.peerClosed),
                ])
        }

        @Test("a share that already ended gets nothing from stopAll")
        func endedShareGetsNothing() async throws {
            let rig = Rig([.show(Rig.pane), .listRequest(1)], then: .staysOpen)
            async let served: Void = rig.session.run()
            await rig.connection.waitForSent { $0.count == 2 }

            try rig.firstStart().sink.end(.windowClosed)
            await rig.connection.waitForSent { $0.contains(Self.windowClosed) }
            await rig.registry.stopAll(.stoppedAtMac)

            #expect(rig.connection.sent.dropFirst(2) == [Self.windowClosed])
            #expect(try rig.firstStart().stream.stopCount == 1)
            rig.connection.hangUp()
            await served
            #expect(rig.connection.sent.dropFirst(2) == [Self.windowClosed])
        }

        @Test("the session can show again after a stop")
        func showsAgain() async throws {
            let rig = Rig([.show(Rig.pane), .listRequest(1)], then: .staysOpen)
            async let served: Void = rig.session.run()
            await rig.connection.waitForSent { $0.count == 2 }

            await rig.registry.stopAll(.stoppedAtMac)
            rig.connection.push(.show(Rig.pane))
            await rig.log.wait(for: .sharing(windowID: 42), count: 2)

            #expect(rig.capture.started.count == 2)
            #expect(try rig.firstStart().stream.stopCount == 1)
            #expect(rig.capture.started.last?.stream.stopCount == 0)
            let share = Share(
                id: 0, appName: "Safari", windowTitle: "GitHub", sshClient: .reported(nil))
            #expect(await rig.shareLabels() == [share])
            #expect(rig.connection.sent.last == Self.stoppedAtMac)
            rig.connection.hangUp()
            await served
        }

        // The registry lists the share before its session installs it, and
        // the stop starts as it is listed, so it may come before or after
        // the install. Either way the share stops, with one reply. The list
        // reply means the session has finished the `show`.
        @Test("a share listed but not yet installed when stopAll runs still stops, with one reply")
        func stopsShareBeforeInstall() async throws {
            let stopper = StopWhenListed()
            let registry = ShareRegistry(onChange: stopper.changed)
            stopper.watch(registry)
            let rig = Rig([.show(Rig.pane), .listRequest(1)], then: .staysOpen, registry: registry)
            async let served: Void = rig.session.run()

            await stopper.stopped()
            await rig.connection.waitForSent { $0.contains(Self.listReply) }

            #expect(try rig.firstStart().stream.stopCount == 1)
            #expect(await registry.current().isEmpty)
            #expect(rig.connection.sent.filter { $0 == Self.stoppedAtMac }.count == 1)
            #expect(rig.connection.sent.count == 3)
            rig.connection.hangUp()
            await served
            #expect(try rig.firstStart().stream.stopCount == 1)
            #expect(rig.connection.sent.count == 3)
            #expect(
                rig.log.events == [
                    .started, .sharing(windowID: 42), .stoppedSharing(windowID: 42),
                    .ended(.peerClosed),
                ])
        }

        // Remote viewing goes off while the show's capture starts: after
        // the show's check, before the registry lists the share, so the
        // switch's stop finds nothing. The show checks the switch again
        // once the share is installed, and stops it. The list reply means
        // the session has finished the `show`.
        @Test("a show whose remote viewing goes off before its install stops, with one reply")
        func remoteViewingOffBeforeInstall() async throws {
            let registry = ShareRegistry { _ in }
            let sharing = SharingSwitch(store: FakeSettings(), registry: registry)
            let rig = Rig(
                [.show(Rig.pane), .listRequest(1)], then: .staysOpen,
                capture: FakeCapture(starts: .held), registry: registry, sharing: sharing)
            async let served: Void = rig.session.run()
            await rig.capture.waitForStartRequests(1)

            await sharing.set(.disallowed)
            rig.capture.releaseStarts()
            await rig.connection.waitForSent { $0.contains(Self.listReply) }

            let expected: [Message] = [.hello(.current), Self.remoteViewingOff, Self.listReply]
            #expect(rig.connection.sent == expected)
            #expect(try rig.firstStart().stream.stopCount == 1)
            #expect(await rig.registry.current().isEmpty)
            rig.connection.hangUp()
            await served
            #expect(rig.connection.sent == expected)
            #expect(try rig.firstStart().stream.stopCount == 1)
            #expect(
                rig.log.events == [
                    .started, .sharing(windowID: 42), .stoppedSharing(windowID: 42),
                    .ended(.peerClosed),
                ])
        }

        @Test("stopAll stops every session's share")
        func stopsEverySession() async throws {
            let registry = ShareRegistry { _ in }
            let first = Rig(
                [.show(Rig.pane), .listRequest(1)], then: .staysOpen, registry: registry)
            let second = Rig(
                [.show(Rig.pane), .listRequest(1)], then: .staysOpen, registry: registry)
            async let firstServed: Void = first.session.run()
            async let secondServed: Void = second.session.run()
            await first.connection.waitForSent { $0.count == 2 }
            await second.connection.waitForSent { $0.count == 2 }

            await registry.stopAll(.stoppedAtMac)

            #expect(await registry.current().isEmpty)
            for rig in [first, second] {
                #expect(rig.connection.sent.last == Self.stoppedAtMac)
                #expect(try rig.firstStart().stream.stopCount == 1)
                rig.connection.hangUp()
            }
            await firstServed
            await secondServed
        }
    }
}

// Stops every share from the menu as soon as the first is listed: the stop
// races the session installing that share.
private final class StopWhenListed: Sendable {
    private struct State {
        var registry: ShareRegistry?
        var hasStarted = false
    }

    private let state = Mutex(State())
    private let returns = WaitableList<Void>()

    // The registry to stop; set before anything is shared.
    func watch(_ registry: ShareRegistry) {
        state.withLock { $0.registry = registry }
    }

    // The registry's `onChange`: starts the stop at the first share.
    func changed(_ shares: [Share]) {
        let registry = state.withLock { state -> ShareRegistry? in
            guard !shares.isEmpty, !state.hasStarted else {
                return nil
            }

            state.hasStarted = true
            return state.registry
        }
        guard let registry else {
            return
        }

        Task { [returns] in
            await registry.stopAll(.stoppedAtMac)
            returns.append(())
        }
    }

    // Returns once the stop has started and returned.
    func stopped() async {
        await returns.wait(forCount: 1)
    }
}
