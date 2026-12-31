import Foundation
import SashwireTestSupport
import Testing

@testable import SashwireAppCore
@testable import SashwireCore

// Handshake, peer checks, listing and protocol errors. Showing a window is
// in AppSessionTests+Show.swift; how sessions and shares end, in
// AppSessionTests+Ending.swift; installed apps and launches, in
// AppSessionTests+Launch.swift.
@Suite("App session", .timeLimit(.minutes(1)))
struct AppSessionTests {
    typealias Fixtures = AppCoreFixtures
    typealias Rig = SessionRig

    // A zsh straight under launchd: not inside an SSH session.
    static let localFacts = PeerFacts(
        uid: 501,
        signature: .satisfiesRequirement,
        runtime: .hardened,
        ancestors: [Rig.ancestor("/bin/zsh", 501), Rig.ancestor("/sbin/launchd", 0)]
    )

    // The refusal for an unfinished setup, compared as the constant.
    static let setupNeeded = SessionReplies.setupNeeded

    static let unsupported = ErrorReply(
        code: .unsupported, message: "This version of Sashwire.app can't do that yet.")

    // MARK: - Handshake and peer checks

    @Test("the app sends its hello first")
    func sendsHelloFirst() async {
        let rig = Rig()

        await rig.session.run()

        #expect(rig.connection.sent.first == .hello(.current))
    }

    @Test("a peer outside an SSH session is told why, then closed without being read")
    func deniedPeerGetsReason() async {
        let rig = Rig(
            [.listRequest(1)], verifier: .facts(Self.localFacts),
            sleeper: FakePollSleeper(.immediate))

        await rig.session.run()

        let reason = ErrorReply(code: .notAllowed, message: PeerDenial.notInSSHSession.message)
        #expect(rig.connection.sent == [.hello(.current), .error(reason)])
        #expect(rig.connection.closeCount == 1)
        #expect(rig.connection.receiveCount == 0)
        #expect(rig.log.events == [.denied(.notInSSHSession)])
        #expect(rig.catalog.callCount == 0)
    }

    @Test("a peer whose facts can't be gathered is denied as unverifiable")
    func unverifiablePeerDenied() async {
        let rig = Rig([.listRequest(1)], verifier: .failure, sleeper: FakePollSleeper(.immediate))

        await rig.session.run()

        let reason = ErrorReply(code: .notAllowed, message: PeerDenial.unverifiable.message)
        #expect(rig.connection.sent == [.hello(.current), .error(reason)])
        #expect(rig.connection.closeCount == 1)
        #expect(rig.log.events == [.denied(.unverifiable)])
    }

    @Test("an allowed session logs its start and its end")
    func logsStartAndEnd() async {
        let rig = Rig()

        await rig.session.run()

        #expect(rig.log.events == [.started, .ended(.peerClosed)])
        #expect(rig.connection.closeCount == 1)
    }

    @Test("a hello that can't be sent ends the session as an I/O error")
    func helloSendFailure() async {
        let connection = FakeConnection(Rig.opening([.listRequest(1)]), sending: .failsAfter(0))
        let rig = Rig(connection: connection)

        await rig.session.run()

        #expect(rig.connection.sent.isEmpty)
        #expect(rig.log.events == [.started, .ended(.ioError)])
        #expect(rig.connection.closeCount == 1)
    }

    // MARK: - Listing

    @Test("a list request gets the listable apps and windows")
    func listReplies() async {
        let rig = Rig([.listRequest(1)], then: .staysOpen)

        await rig.serve(untilSent: 2)

        let apps = CatalogFilter.apps(
            from: [Fixtures.w42], excludingBundleID: "org.vinnyt.sashwire")
        #expect(rig.connection.sent == [.hello(.current), .listReply(1, apps)])
    }

    // The list is answered from a session task, so it goes second: the
    // apps request ahead of it is answered at once.
    @Test("every answer names the request it answers", arguments: [RequestID(0), 7, .largest])
    func answersEcho(id: RequestID) async {
        let rig = Rig([.appsRequest(id), .listRequest(id)], then: .staysOpen)

        await rig.serve(untilSent: 3)

        let apps = CatalogFilter.apps(from: [Fixtures.w42], excludingBundleID: Fixtures.ownBundleID)
        #expect(
            rig.connection.sent == [.hello(.current), .appsReply(id, []), .listReply(id, apps)])
    }

    @Test(
        "a catalog that fails is reported",
        arguments: [
            (CatalogError.permissionMissing, setupNeeded),
            (
                .failed,
                ErrorReply(
                    code: .internal, message: "Sashwire.app couldn't list the windows on screen.")
            ),
        ]
    )
    func listCatalogFailure(error: CatalogError, reply: ErrorReply) async {
        let rig = Rig([.listRequest(1)], then: .staysOpen, catalog: FakeCatalog(failure: error))

        await rig.serve(untilSent: 2)

        #expect(rig.connection.sent == [.hello(.current), .error(reply.keyed(.request(1)))])
    }

    @Test("a reply that can't be sent ends the session as an I/O error")
    func replySendFailure() async {
        let script = Rig.opening([.listRequest(1), .listRequest(2)])
        let rig = Rig(
            connection: FakeConnection(script, then: .staysOpen, sending: .failsAfter(1)))

        await rig.session.run()

        #expect(rig.connection.sent == [.hello(.current)])
        #expect(rig.catalog.callCount == 1)
        #expect(rig.log.events == [.started, .ended(.ioError)])
        #expect(rig.connection.closeCount == 1)
    }

    // MARK: - Missing permissions

    @Test(
        "a request refused for Screen Recording is logged once, so setup can ask for it",
        arguments: MissingAt.allCases
    )
    func missingPermissionReported(missingAt: MissingAt) async {
        let rig = missingAt.rig()

        await rig.serve(untilSent: 2)

        #expect(
            rig.connection.sent == [
                .hello(.current), .error(Self.setupNeeded.keyed(missingAt.key)),
            ])
        #expect(rig.log.events.filter { $0 == .permissionMissing(.screenRecording) }.count == 1)
    }

    // The event is logged before the refusal is sent, so setup hears of
    // it even when the CLI is already gone.
    @Test("a Screen Recording refusal that can't be sent is still logged")
    func unsentRefusalReported() async {
        let connection = FakeConnection(Rig.opening([.listRequest(1)]), sending: .failsAfter(1))
        let rig = Rig(connection: connection, screenRecording: .denied)

        await rig.session.run()

        #expect(rig.connection.sent == [.hello(.current)])
        #expect(
            rig.log.events == [
                .started, .permissionMissing(.screenRecording), .ended(.ioError),
            ])
    }

    @Test(
        "other refusals aren't logged as a missing permission",
        arguments: [
            (
                Message.show(PaneSize(windowID: 99, pixelWidth: 800, pixelHeight: 460)),
                FakeCatalog([Fixtures.w42])
            ),
            (.listRequest(1), FakeCatalog(failure: .failed)),
        ]
    )
    func otherErrorsNotReported(request: Message, catalog: FakeCatalog) async {
        let rig = Rig([request], then: .staysOpen, catalog: catalog)

        await rig.serve(untilSent: 2)

        #expect(rig.connection.sent.count == 2)
        #expect(rig.log.events == [.started, .ended(.peerClosed)])
    }

    // MARK: - Requests this slice doesn't serve, and protocol errors

    @Test(
        "a request this version doesn't serve is refused and the session goes on",
        arguments: [
            (Message.menuRequest(1, windowID: 42), ErrorKey.request(1)),
            (.menuPress(MenuPress(windowID: 42, index: 0)), .window(42)),
        ]
    )
    func unsupportedRequest(request: Message, key: ErrorKey) async {
        let rig = Rig([request, .listRequest(2)], then: .staysOpen)

        await rig.serve(untilSent: 3)

        let apps = CatalogFilter.apps(from: [Fixtures.w42], excludingBundleID: Fixtures.ownBundleID)
        #expect(
            rig.connection.sent == [
                .hello(.current), .error(Self.unsupported.keyed(key)), .listReply(2, apps),
            ])
    }

    @Test(
        "a message only the app sends ends the session as a protocol error",
        arguments: [
            Message.listReply(1, []),
            .appsReply(1, []),
            .launchReply(
                1,
                AppEntry(
                    pid: 7, bundleID: "com.apple.Notes", name: "Notes",
                    windows: [WindowEntry(id: 9, title: "", width: 600, height: 400)])),
            .frame(Rig.frame(1)),
            .status(
                Status(remoteViewing: .allowed, screenRecording: .granted, accessibility: .denied)),
            .menuReply(1, MenuReply(windowID: 42, entries: [])),
            .error(ErrorReply(code: .internal, message: "no")),
        ]
    )
    func serverOnlyMessageEndsSession(message: Message) async {
        let rig = Rig([message, .listRequest(1)])

        await rig.session.run()

        #expect(rig.log.events == [.started, .ended(.protocolError)])
        #expect(rig.connection.sent == [.hello(.current)])
        #expect(rig.connection.closeCount == 1)
    }

    @Test(
        "a CLI of another protocol version is closed",
        arguments: [
            FakeConnection.Incoming.failure(WireError.versionMismatch(peer: 1)),
            .message(.hello(Hello(version: 1, release: "9.0.0"))),
        ]
    )
    func versionMismatchCloses(hello: FakeConnection.Incoming) async {
        let connection = FakeConnection([hello, .message(.listRequest(1))])
        let rig = Rig(connection: connection)

        await rig.session.run()

        #expect(rig.log.events == [.started, .ended(.versionMismatch(peer: 1))])
        #expect(rig.connection.sent == [.hello(.current)])
        #expect(rig.connection.closeCount == 1)
    }

    @Test(
        "a CLI that breaks the handshake or the framing ends the session as a protocol error",
        arguments: [
            [Message.listRequest(1)].map(FakeConnection.Incoming.message),
            Rig.opening([.hello(.current)]),
            Rig.opening([]) + [.failure(WireError.malformed(.show))],
            [.failure(WireError.handshakeRequired)],
        ]
    )
    func brokenProtocolEndsSession(script: [FakeConnection.Incoming]) async {
        let rig = Rig(connection: FakeConnection(script))

        await rig.session.run()

        #expect(rig.log.events == [.started, .ended(.protocolError)])
        #expect(rig.connection.sent == [.hello(.current)])
        #expect(rig.connection.closeCount == 1)
    }

    @Test("a read that fails ends the session as an I/O error")
    func receiveFailureIsIOError() async {
        let rig = Rig(
            connection: FakeConnection(Rig.opening([]) + [.failure(FakeConnection.Failure())]))

        await rig.session.run()

        #expect(rig.log.events == [.started, .ended(.ioError)])
        #expect(rig.connection.closeCount == 1)
    }

    // MARK: - Logs

    @Test("the log never holds titles, app names, the client label or the peer's strings")
    func neverLogsTitles() async throws {
        let secret = "SECRET\u{1B}]52;c;"
        let window = Fixtures.window(id: 42, appName: secret + "app", title: secret + "title")
        let shown = Rig(
            [
                .clientInfo(ClientInfo(sshClient: secret + "client")), .listRequest(1),
                .show(Rig.pane),
            ],
            then: .staysOpen, catalog: FakeCatalog([window]))
        let denied = Rig(
            verifier: .facts(
                PeerFacts(
                    uid: 501, signature: .failsRequirement(teamID: secret, identifier: secret),
                    runtime: .hardened, ancestors: [])),
            sleeper: FakePollSleeper(.immediate))

        async let served: Void = shown.session.run()
        await shown.log.wait(for: .sharing(windowID: 42))
        try shown.firstStart().sink.end(.windowClosed)
        await shown.log.wait(for: .stoppedSharing(windowID: 42))
        shown.connection.hangUp()
        await served
        await denied.session.run()

        let lines = (shown.log.events + denied.log.events).map(\.description)
        #expect(lines.count == 5)
        #expect(!lines.contains { $0.contains("SECRET") })
    }
}

extension AppSessionTests {
    // A request, and the check that finds Screen Recording missing for it.
    enum MissingAt: CaseIterable, Sendable {
        case listPermission, showPermission, listCatalog, showCatalog, showReader, showCapture

        // What the refusal names: list request 1, or window 42 for a show.
        var key: ErrorKey {
            switch self {
            case .listPermission, .listCatalog:
                .request(1)
            case .showPermission, .showCatalog, .showReader, .showCapture:
                .window(42)
            }
        }

        // A session whose one request is refused at this check, and whose
        // CLI stays connected.
        func rig() -> Rig {
            switch self {
            case .listPermission:
                Rig([.listRequest(1)], then: .staysOpen, screenRecording: .denied)
            case .showPermission:
                Rig([.show(Rig.pane)], then: .staysOpen, screenRecording: .denied)
            case .listCatalog:
                Rig(
                    [.listRequest(1)], then: .staysOpen,
                    catalog: FakeCatalog(failure: .permissionMissing))
            case .showCatalog:
                Rig(
                    [.show(Rig.pane)], then: .staysOpen,
                    catalog: FakeCatalog(failure: .permissionMissing))
            case .showReader:
                Rig([.show(Rig.pane)], then: .staysOpen, reader: [.failure(.permissionMissing)])
            case .showCapture:
                Rig(
                    [.show(Rig.pane)], then: .staysOpen,
                    capture: FakeCapture(startFailure: .permissionMissing))
            }
        }
    }
}
