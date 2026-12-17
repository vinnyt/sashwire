import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

extension AppSessionTests {
    // After the handshake every error names what it answers: a refused
    // request its id, a refusal or end about a window that window, so the
    // CLI can route each by its key. A refusal before the handshake names
    // nothing.
    @Suite("App session: errors name their request or window", .timeLimit(.minutes(1)))
    struct Keys {
        // MARK: - Requests

        @Test(
            "a refused or failed list names its request",
            arguments: [
                (Permission.denied, FakeCatalog([Fixtures.w42]), SessionReplies.setupNeeded),
                (.granted, FakeCatalog(failure: .failed), SessionReplies.listFailed),
            ]
        )
        func listNamesRequest(
            accessibility: Permission, catalog: FakeCatalog, reply: ErrorReply
        ) async {
            let rig = Rig(
                [.listRequest(7)], then: .staysOpen, catalog: catalog,
                accessibility: accessibility)

            await rig.serve(untilSent: 2)

            #expect(rig.connection.sent == [.hello(.current), .error(reply.keyed(.request(7)))])
        }

        @Test("a refused apps list names its request")
        func appsNamesRequest() async {
            let rig = Rig([.appsRequest(8)], accessibility: .denied)

            await rig.session.run()

            #expect(
                rig.connection.sent == [
                    .hello(.current), .error(SessionReplies.setupNeeded.keyed(.request(8))),
                ])
        }

        @Test(
            "a refused or failed launch names its request",
            arguments: [
                (
                    RemoteViewing.disallowed, FakeLauncher.Answer.started(pid: 77),
                    SessionReplies.remoteViewingOff
                ),
                (.allowed, .fails, SessionReplies.couldNotStart("Notes")),
            ]
        )
        func launchNamesRequest(
            viewing: RemoteViewing, answer: FakeLauncher.Answer, reply: ErrorReply
        ) async {
            let rig = Rig(
                [.launch(3, Launch.notes)], then: .staysOpen, remoteViewing: viewing,
                scanner: FakeAppScanner([Fixtures.notesBundle]), launcher: FakeLauncher(answer))

            await Launch.serve(rig, untilSent: 2)

            #expect(rig.connection.sent == [.hello(.current), .error(reply.keyed(.request(3)))])
        }

        // The waiting launch, 3, has no answer yet; the refusal is 4's.
        @Test("a second launch while one waits is refused under its own id")
        func busyLaunchNamesItsRequest() async {
            let rig = Rig(
                [.launch(3, Launch.notes), .launch(4, Launch.notes)], then: .staysOpen,
                scanner: FakeAppScanner([Fixtures.notesBundle]), launcher: FakeLauncher(.hangs))

            await Launch.serve(rig, untilSent: 2)

            #expect(
                rig.connection.sent.contains(.error(SessionReplies.launchBusy.keyed(.request(4)))))
        }

        // MARK: - Windows

        @Test(
            "a refused show or resize names its window",
            arguments: [
                (
                    RemoteViewing.allowed,
                    [Message.show(PaneSize(windowID: 42, pixelWidth: 0, pixelHeight: 460))],
                    SessionReplies.emptyPane
                ),
                (.disallowed, [.show(Rig.pane)], SessionReplies.remoteViewingOff),
                (
                    .allowed,
                    [
                        .show(Rig.pane),
                        .resize(PaneSize(windowID: 42, pixelWidth: 0, pixelHeight: 0)),
                    ],
                    SessionReplies.emptyPane
                ),
            ]
        )
        func showNamesWindow(viewing: RemoteViewing, requests: [Message], reply: ErrorReply) async {
            let rig = Rig(requests, remoteViewing: viewing)

            await rig.session.run()

            #expect(rig.connection.sent == [.hello(.current), .error(reply.keyed(.window(42)))])
        }

        // A share is installed once the session has handled a request
        // after its `show`: the list reply.
        @Test("a share's end and Stop all sharing name the window", arguments: ShareEnding.allCases)
        func shareEndNamesWindow(ending: ShareEnding) async throws {
            let rig = Rig([.show(Rig.pane), .listRequest(1)], then: .staysOpen)
            async let served: Void = rig.session.run()
            await rig.connection.waitForSent { $0.count == 2 }

            try await ending.end(rig)
            await rig.connection.waitForSent { $0.count == 3 }
            rig.connection.hangUp()
            await served

            #expect(rig.connection.sent.last == .error(ending.reply.keyed(.window(42))))
        }

        @Test(
            "refused input names its window",
            arguments: [
                (RemoteViewing.disallowed, Permission.granted, SessionReplies.remoteViewingOff),
                (.allowed, .denied, SessionReplies.setupNeeded),
            ]
        )
        func inputNamesWindow(
            viewing: RemoteViewing, accessibility: Permission, reply: ErrorReply
        ) async {
            let rig = Rig([.show(Rig.pane)], then: .staysOpen)
            async let served: Void = rig.session.run()
            await rig.log.wait(for: .sharing(windowID: 42))

            rig.settings.set(viewing)
            rig.permissions.set(.accessibility, accessibility)
            rig.connection.push(.input(Fixtures.keyDown(0, "a")))
            await rig.connection.waitForSent { $0.count == 2 }
            rig.connection.hangUp()
            await served

            #expect(rig.connection.sent == [.hello(.current), .error(reply.keyed(.window(42)))])
        }

        @Test("a menu request is refused under its id, a menu press under its window")
        func menuNamesRequestOrWindow() async {
            let rig = Rig([
                .menuRequest(5, windowID: 42), .menuPress(MenuPress(windowID: 42, index: 3)),
            ])

            await rig.session.run()

            #expect(
                rig.connection.sent == [
                    .hello(.current), .error(SessionReplies.unsupported.keyed(.request(5))),
                    .error(SessionReplies.unsupported.keyed(.window(42))),
                ])
        }

        // MARK: - Setup and the handshake

        @Test("a keyed setup refusal is still noted for setup")
        func keyedRefusalNoted() async {
            let rig = Rig([.listRequest(7)], accessibility: .denied)

            await rig.session.run()

            #expect(rig.log.events.contains(.permissionMissing(.accessibility)))
        }

        // The peer was refused before it sent anything, so there is no
        // request or window to name.
        @Test("a refusal before the handshake names nothing")
        func denialNamesNothing() async throws {
            let rig = Rig(
                [.listRequest(1)], verifier: .facts(AppSessionTests.localFacts),
                sleeper: FakePollSleeper(.immediate))

            await rig.session.run()

            let denial = try #require(Launch.errorReply(in: rig.connection.sent.last))
            #expect(denial == SessionReplies.denied(.notInSSHSession))
            #expect(denial.key == nil)
        }
    }
}

extension AppSessionTests {
    // How a share is ended from outside the CLI.
    enum ShareEnding: CaseIterable, Sendable {
        // The capture saw the window close.
        case windowClosed

        // The person at the Mac chose Stop all sharing.
        case stoppedAtMac

        // What the CLI is told.
        var reply: ErrorReply {
            switch self {
            case .windowClosed:
                SessionReplies.windowClosed
            case .stoppedAtMac:
                SessionReplies.stoppedAtMac
            }
        }

        // Ends `rig`'s share this way.
        func end(_ rig: Rig) async throws {
            switch self {
            case .windowClosed:
                try rig.firstStart().sink.end(.windowClosed)
            case .stoppedAtMac:
                await rig.registry.stopAll(.stoppedAtMac)
            }
        }
    }
}
