import SashwireAppCore
import SashwireTestSupport
import Testing

@testable import SashwireCore

extension AppSessionTests {
    // Showing a window: refusals, frames, resizing, hiding and replacing.
    @Suite("App session: show", .timeLimit(.minutes(1)))
    struct Show {
        static let captureFailed = ErrorReply(
            code: .internal, message: "Sashwire.app couldn't capture the window.")

        static let emptyPane = ErrorReply(code: .malformed, message: "The pane has no pixels.")

        // MARK: - Starting

        @Test("show starts capturing the window for the pane, labelled with the CLI's client")
        func showStartsCapture() async throws {
            let rig = Rig([.clientInfo(Rig.client), .show(Rig.pane)], then: .staysOpen)
            async let served: Void = rig.session.run()

            await rig.log.wait(for: .sharing(windowID: 42))

            let config = try Rig.config(PixelSize(width: 800, height: 460))
            #expect(rig.capture.started.map(\.windowID) == [42])
            #expect(rig.capture.started.map(\.config) == [config])
            let share = Share(
                id: 0, appName: "Safari", windowTitle: "GitHub", sshClient: .reported("10.0.0.12"))
            #expect(await rig.shareLabels() == [share])
            #expect(rig.log.events == [.started, .sharing(windowID: 42)])
            rig.connection.hangUp()
            await served
        }

        @Test("a share started before any client info has no client label")
        func showWithoutClientInfo() async {
            let rig = Rig([.show(Rig.pane)], then: .staysOpen)
            async let served: Void = rig.session.run()

            await rig.log.wait(for: .sharing(windowID: 42))

            let share = Share(
                id: 0, appName: "Safari", windowTitle: "GitHub", sshClient: .reported(nil))
            #expect(await rig.shareLabels() == [share])
            rig.connection.hangUp()
            await served
        }

        // The CLI's SSH_CONNECTION is the SSH user's to set: here it claims
        // this Mac, from the laptop.
        @Test("a share is labelled with the client the session's connection shows, not the CLI's")
        func showLabelledWithVerifiedClient() async {
            let laptop = SessionClient(address: IPAddress(ipv4: 10, 0, 0, 12), isViaThisMac: false)
            let facts = PeerFacts(
                uid: 501, signature: .satisfiesRequirement, runtime: .hardened,
                ancestors: Rig.allowedFacts.ancestors, client: laptop)
            let claim = ClientInfo(sshConnection: "127.0.0.1 1 127.0.0.1 22")
            let rig = Rig(
                [.clientInfo(claim), .show(Rig.pane)], then: .staysOpen,
                verifier: .facts(facts))
            async let served: Void = rig.session.run()

            await rig.log.wait(for: .sharing(windowID: 42))

            let share = Share(
                id: 0, appName: "Safari", windowTitle: "GitHub", sshClient: .verified(laptop))
            #expect(await rig.shareLabels() == [share])
            rig.connection.hangUp()
            await served
        }

        @Test("frames from capture are sent to the CLI")
        func framesForwarded() async throws {
            let rig = Rig([.show(Rig.pane)], then: .staysOpen)
            async let served: Void = rig.session.run()
            await rig.log.wait(for: .sharing(windowID: 42))

            try rig.firstStart().sink.deliver(Rig.frame(1))
            await rig.connection.waitForSent { $0.contains(.frame(Rig.frame(1))) }

            #expect(rig.connection.sent == [.hello(.current), .frame(Rig.frame(1))])
            rig.connection.hangUp()
            await served
        }

        @Test("frames that arrive while one is being sent are dropped for the newest")
        func dropsStaleFrames() async throws {
            let connection = FakeConnection(
                Rig.opening([.show(Rig.pane)]), then: .staysOpen, frames: .held)
            let rig = Rig(connection: connection)
            async let served: Void = rig.session.run()
            await rig.log.wait(for: .sharing(windowID: 42))
            let sink = try rig.firstStart().sink

            sink.deliver(Rig.frame(1))
            await connection.waitForAttempted { $0.contains(.frame(Rig.frame(1))) }
            sink.deliver(Rig.frame(2))
            sink.deliver(Rig.frame(3))
            connection.releaseFrames()
            await connection.waitForSent { Rig.sequences($0).count == 2 }

            connection.hangUp()
            await served
            #expect(Rig.sequences(connection.sent) == [1, 3])
        }

        @Test("a pane larger than any frame is captured as at the largest frame")
        func hugePaneClamped() async throws {
            let pane = PaneSize(windowID: 42, pixelWidth: .max, pixelHeight: .max)
            let rig = Rig([.show(pane)], then: .staysOpen)
            async let served: Void = rig.session.run()

            await rig.log.wait(for: .sharing(windowID: 42))

            let largest = PixelSize(width: 8192, height: 8192)
            #expect(rig.capture.started.map(\.config) == [try Rig.config(largest)])
            rig.connection.hangUp()
            await served
        }

        // MARK: - Refusals

        @Test("show is refused while remote viewing is off")
        func remoteViewingOff() async {
            let rig = Rig([.show(Rig.pane)], remoteViewing: .disallowed)

            await rig.session.run()

            let reply = ErrorReply(
                code: .notAllowed,
                message: "Remote viewing is turned off in Sashwire's menu on the Mac.")
            #expect(rig.connection.sent == [.hello(.current), .error(reply.keyed(.window(42)))])
            #expect(rig.capture.started.isEmpty)
        }

        // The owner turned remote viewing off in this run. Then the stored
        // value flips back, as `defaults delete` from an SSH shell would.
        // The session reads the menu's switch, which doesn't follow it.
        @Test("show stays refused when the store flips back behind the switch")
        func storeFlipsBehindSwitch() async {
            let store = FakeSettings()
            let registry = ShareRegistry { _ in }
            let sharing = SharingSwitch(store: store, registry: registry)
            await sharing.set(.disallowed)
            store.set(.allowed)
            let rig = Rig([.show(Rig.pane)], registry: registry, sharing: sharing)

            await rig.session.run()

            let reply = ErrorReply(
                code: .notAllowed,
                message: "Remote viewing is turned off in Sashwire's menu on the Mac.")
            #expect(rig.connection.sent == [.hello(.current), .error(reply.keyed(.window(42)))])
            #expect(rig.capture.started.isEmpty)
        }

        @Test("show of a window that isn't on screen is refused")
        func showUnknownWindow() async {
            let pane = PaneSize(windowID: 99, pixelWidth: 800, pixelHeight: 460)
            let rig = Rig([.show(pane)])

            await rig.session.run()

            let reply = ErrorReply(
                code: .noSuchWindow, message: "No window with id 99 is on screen.")
            #expect(rig.connection.sent == [.hello(.current), .error(reply.keyed(.window(99)))])
        }

        @Test("show of a window the list leaves out is refused like an unknown one")
        func showFilteredWindowRefused() async {
            let overlay = Fixtures.window(id: 50, layer: 25)
            let pane = PaneSize(windowID: 50, pixelWidth: 800, pixelHeight: 460)
            let rig = Rig([.show(pane)], catalog: FakeCatalog([Fixtures.w42, overlay]))

            await rig.session.run()

            let reply = ErrorReply(
                code: .noSuchWindow, message: "No window with id 50 is on screen.")
            #expect(rig.connection.sent == [.hello(.current), .error(reply.keyed(.window(50)))])
            #expect(rig.capture.started.isEmpty)
        }

        @Test(
            "show into a pane with no pixels is refused as malformed",
            arguments: [
                PaneSize(windowID: 42, pixelWidth: 0, pixelHeight: 460),
                PaneSize(windowID: 42, pixelWidth: 800, pixelHeight: 0),
            ]
        )
        func showZeroPane(pane: PaneSize) async {
            let rig = Rig([.show(pane)])

            await rig.session.run()

            #expect(
                rig.connection.sent == [
                    .hello(.current), .error(Self.emptyPane.keyed(.window(42))),
                ])
            #expect(rig.catalog.callCount == 0)
        }

        @Test("show into a pane with no pixels leaves a running share as it is")
        func showZeroPaneKeepsShare() async throws {
            let empty = PaneSize(windowID: 42, pixelWidth: 0, pixelHeight: 0)
            let rig = Rig([.show(Rig.pane), .show(empty)], then: .staysOpen)
            async let served: Void = rig.session.run()

            await rig.connection.waitForSent {
                $0.contains(.error(Self.emptyPane.keyed(.window(42))))
            }

            #expect(rig.capture.started.count == 1)
            #expect(try rig.firstStart().stream.stopCount == 0)
            #expect(await rig.registry.current().count == 1)
            rig.connection.hangUp()
            await served
        }

        @Test(
            "show reports a catalog that fails",
            arguments: [
                (CatalogError.permissionMissing, AppSessionTests.setupNeeded),
                (
                    .failed,
                    ErrorReply(
                        code: .internal,
                        message: "Sashwire.app couldn't list the windows on screen.")
                ),
            ]
        )
        func showCatalogFailure(error: CatalogError, reply: ErrorReply) async {
            let rig = Rig([.show(Rig.pane)], catalog: FakeCatalog(failure: error))

            await rig.session.run()

            #expect(rig.connection.sent == [.hello(.current), .error(reply.keyed(.window(42)))])
        }

        @Test(
            "show reports a window it can't place",
            arguments: [
                (FakeReader.Answer.failure(.permissionMissing), AppSessionTests.setupNeeded),
                (.failure(.failed), captureFailed),
                (
                    .window(nil),
                    ErrorReply(code: .noSuchWindow, message: "No window with id 42 is on screen.")
                ),
                (
                    .window(
                        WindowSnapshot(
                            frame: Fixtures.rect(5000, 5000, 400, 300), displays: [Fixtures.main])),
                    ErrorReply(code: .noSuchWindow, message: "No window with id 42 is on screen.")
                ),
            ]
        )
        func showUnplaceable(answer: FakeReader.Answer, reply: ErrorReply) async {
            let rig = Rig([.show(Rig.pane)], reader: [answer])

            await rig.session.run()

            #expect(rig.connection.sent == [.hello(.current), .error(reply.keyed(.window(42)))])
            #expect(rig.capture.started.isEmpty)
        }

        @Test(
            "show reports a capture that won't start, and shares nothing",
            arguments: [
                (CaptureError.permissionMissing, AppSessionTests.setupNeeded),
                (
                    .noSuchWindow,
                    ErrorReply(code: .noSuchWindow, message: "No window with id 42 is on screen.")
                ),
                (.failed, captureFailed),
            ]
        )
        func showStartFailure(error: CaptureError, reply: ErrorReply) async {
            let rig = Rig([.show(Rig.pane)], capture: FakeCapture(startFailure: error))

            await rig.session.run()

            // A refusal for the missing permission is logged, for setup.
            let reported: [SessionEvent] =
                error == .permissionMissing ? [.permissionMissing(.screenRecording)] : []
            #expect(rig.connection.sent == [.hello(.current), .error(reply.keyed(.window(42)))])
            #expect(await rig.registry.current().isEmpty)
            #expect(rig.log.events == [.started] + reported + [.ended(.peerClosed)])
        }
    }
}
