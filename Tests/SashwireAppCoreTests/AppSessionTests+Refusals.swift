import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

extension AppSessionTests {
    // Repeated refusals for a missing permission. Setup brings its window
    // forward for each `.permissionMissing` logged, and the picker asks
    // every 2 seconds, so a session logs only the first refusal of a run.
    // Which requests are refused, and for what, is in
    // AppSessionTests+Setup.swift.
    @Suite("App session: permission refusals", .timeLimit(.minutes(1)))
    struct Refusals {
        static let missing = SessionEvent.permissionMissing(.screenRecording)
        // The refusal of request `id` while setup is unfinished.
        static func refusal(_ id: RequestID) -> Message {
            .error(SessionReplies.setupNeeded.keyed(.request(id)))
        }

        // How many times `log` says Screen Recording is missing.
        static func missingCount(in log: RecordingLog) -> Int {
            log.events.filter { $0 == missing }.count
        }

        // Whichever request is refused, the run is the session's one run.
        @Test(
            "a refused launch and a refused list share one run",
            arguments: [
                [Message.launch(1, Launch.notes), .listRequest(2)],
                [.listRequest(1), .launch(2, Launch.notes)],
            ]
        )
        func launchAndListShareRun(requests: [Message]) async {
            let rig = Rig(
                requests, screenRecording: .denied, scanner: FakeAppScanner([Fixtures.notesBundle]))

            await rig.session.run()

            #expect(rig.connection.sent == [.hello(.current), Self.refusal(1), Self.refusal(2)])
            #expect(rig.log.events == [.started, Self.missing, .ended(.peerClosed)])
        }

        // MARK: - Repeated refusals

        // Has the CLI send `request` once Screen Recording reads
        // `permission`, and returns once the session has sent `count`
        // messages.
        static func ask(
            _ rig: Rig, _ request: Message, with permission: Permission, untilSent count: Int
        ) async {
            rig.permissions.set(.screenRecording, permission)
            rig.connection.push(request)
            await rig.connection.waitForSent { $0.count == count }
        }

        @Test("two Screen Recording refusals in a row log the permission once")
        func refusalsLogOnce() async {
            let rig = Rig([.listRequest(1), .listRequest(2)], screenRecording: .denied)

            await rig.session.run()

            #expect(rig.connection.sent == [.hello(.current), Self.refusal(1), Self.refusal(2)])
            #expect(rig.log.events == [.started, Self.missing, .ended(.peerClosed)])
        }

        @Test("a refusal after a success logs again")
        func refusalAfterSuccess() async {
            let rig = Rig([.listRequest(1)], then: .staysOpen, screenRecording: .denied)
            async let served: Void = rig.session.run()
            await rig.connection.waitForSent { $0.count == 2 }

            await Self.ask(rig, .listRequest(2), with: .granted, untilSent: 3)
            await Self.ask(rig, .listRequest(3), with: .denied, untilSent: 4)
            rig.connection.hangUp()
            await served

            let apps = CatalogFilter.apps(
                from: [Fixtures.w42], excludingBundleID: Fixtures.ownBundleID)
            #expect(
                rig.connection.sent == [
                    .hello(.current), Self.refusal(1), .listReply(2, apps), Self.refusal(3),
                ])
            #expect(rig.log.events == [.started, Self.missing, Self.missing, .ended(.peerClosed)])
        }

        // Only an answer that isn't an error is a success.
        @Test("a refusal for another reason doesn't count as a success")
        func otherRefusalKeepsRun() async {
            let rig = Rig(
                [.listRequest(1), .menuRequest(2, windowID: 42), .listRequest(3)],
                screenRecording: .denied)

            await rig.session.run()

            #expect(
                rig.connection.sent == [
                    .hello(.current), Self.refusal(1),
                    .error(SessionReplies.unsupported.keyed(.request(2))),
                    Self.refusal(3),
                ])
            #expect(Self.missingCount(in: rig.log) == 1)
        }

        // A show that goes ahead sends no reply: the frames follow.
        @Test("a successful show counts as a success")
        func showResets() async {
            let rig = Rig([.listRequest(1)], then: .staysOpen, screenRecording: .denied)
            async let served: Void = rig.session.run()
            await rig.connection.waitForSent { $0.count == 2 }

            rig.permissions.set(.screenRecording, .granted)
            rig.connection.push(.show(Rig.pane))
            await rig.log.wait(for: .sharing(windowID: 42))
            await Self.ask(rig, .listRequest(1), with: .denied, untilSent: 3)
            rig.connection.hangUp()
            await served

            #expect(rig.connection.sent == [.hello(.current), Self.refusal(1), Self.refusal(1)])
            #expect(
                rig.log.events == [
                    .started, Self.missing, .sharing(windowID: 42), Self.missing,
                    .stoppedSharing(windowID: 42), .ended(.peerClosed),
                ])
        }

        // A launch that goes ahead answers only once it has its answer:
        // going ahead is the success. Here Notes never shows a window, so
        // the launch sends nothing before the next refusal.
        @Test("a launch that goes ahead counts as a success")
        func launchResetsRun() async {
            let rig = Rig(
                [.listRequest(1)], then: .staysOpen, screenRecording: .denied,
                scanner: FakeAppScanner([Fixtures.notesBundle]),
                launcher: FakeLauncher(.started(pid: 77)))
            async let served: Void = rig.session.run()
            await rig.connection.waitForSent { $0.count == 2 }

            rig.permissions.set(.screenRecording, .granted)
            rig.connection.push(.launch(2, Launch.notes))
            await rig.launcher.waitForOpens(1)
            await Self.ask(rig, .listRequest(3), with: .denied, untilSent: 3)
            rig.connection.hangUp()
            await served

            #expect(rig.connection.sent == [.hello(.current), Self.refusal(1), Self.refusal(3)])
            #expect(rig.log.events == [.started, Self.missing, Self.missing, .ended(.peerClosed)])
        }

        // MARK: - Remote viewing

        // The session reads the switch for each request, so turning it
        // back on in the menu serves the next show in the same session.
        @Test("a show refused while off is served once it is back on, with no restart")
        func servedOnceBackOn() async {
            let registry = ShareRegistry { _ in }
            let sharing = SharingSwitch(
                store: FakeSettings(remoteViewing: .disallowed), registry: registry)
            let rig = Rig(
                [.show(Rig.pane)], then: .staysOpen, registry: registry, sharing: sharing)
            async let served: Void = rig.session.run()
            await rig.connection.waitForSent { $0.count == 2 }

            await sharing.set(.allowed)
            rig.connection.push(.show(Rig.pane))
            await rig.log.wait(for: .sharing(windowID: 42))

            let refusal = Message.error(SessionReplies.remoteViewingOff.keyed(.window(42)))
            #expect(rig.connection.sent == [.hello(.current), refusal])
            #expect(rig.capture.started.map(\.windowID) == [42])
            #expect(await rig.registry.current().count == 1)
            rig.connection.hangUp()
            await served
        }

        // As when a second SSH session opens while the first's run of
        // refusals goes on: setup hears of each session's first refusal.
        @Test("each session keeps its own count")
        func perSession() async {
            let log = RecordingLog()
            let first = Rig([.listRequest(1)], then: .staysOpen, screenRecording: .denied, log: log)
            let second = Rig(
                [.listRequest(1), .listRequest(2)], screenRecording: .denied, log: log)
            async let served: Void = first.session.run()
            await first.connection.waitForSent { $0.count == 2 }

            await second.session.run()
            #expect(Self.missingCount(in: log) == 2)

            first.connection.push(.listRequest(2))
            await first.connection.waitForSent { $0.count == 3 }
            first.connection.hangUp()
            await served

            #expect(Self.missingCount(in: log) == 2)
        }
    }
}
