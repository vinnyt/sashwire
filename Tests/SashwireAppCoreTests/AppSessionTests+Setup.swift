import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

extension AppSessionTests {
    // Nothing is served until Sashwire's setup at the Mac is finished:
    // Screen Recording and Accessibility both granted, read as each request
    // arrives. Every refusal is `setupNeeded`, and the first of a run
    // brings setup forward. Input while setup is unfinished stops the
    // share. Uses `Input`'s points and presses.
    @Suite("App session: setup", .timeLimit(.minutes(1)))
    struct Setup {
        static let unfinished = [
            UnfinishedSetup(denied: [.screenRecording], asked: .screenRecording),
            UnfinishedSetup(denied: [.accessibility], asked: .accessibility),
            UnfinishedSetup(denied: [.screenRecording, .accessibility], asked: .screenRecording),
        ]

        // The requests that serve windows.
        static let requests: [Message] = [
            .listRequest(1), .show(Rig.pane), .appsRequest(1), .launch(1, Launch.notes),
        ]

        // The refusal while setup is unfinished, naming `key`.
        static func setupNeeded(_ key: ErrorKey) -> Message {
            .error(SessionReplies.setupNeeded.keyed(key))
        }

        // What a refusal of `request`, a show or a request with id 1, names.
        static func key(of request: Message) -> ErrorKey {
            guard case .show(let pane) = request else {
                return .request(1)
            }

            return .window(pane.windowID)
        }

        // What a finished setup lists: window 42, and Notes installed.
        static let windows = CatalogFilter.apps(
            from: [Fixtures.w42], excludingBundleID: Fixtures.ownBundleID)
        static let apps = InstalledAppList.apps(
            from: [Fixtures.notesBundle], excludingBundleID: Fixtures.ownBundleID)

        // A session whose CLI sends `requests`, with the permissions in
        // `denied` denied. Window 42 is on screen and Notes is installed.
        static func rig(
            _ requests: [Message], then ending: FakeConnection.Ending = .hangsUp,
            denied: Set<PermissionKind> = [], remoteViewing: RemoteViewing = .allowed
        ) -> Rig {
            Rig(
                requests, then: ending,
                screenRecording: denied.contains(.screenRecording) ? .denied : .granted,
                accessibility: denied.contains(.accessibility) ? .denied : .granted,
                remoteViewing: remoteViewing, scanner: FakeAppScanner([Fixtures.notesBundle]),
                launcher: FakeLauncher(.started(pid: 77)))
        }

        // Makes the permissions in `denied` read denied, and the others
        // granted, as at the Mac in System Settings.
        static func deny(_ denied: Set<PermissionKind>, in rig: Rig) {
            for kind in PermissionKind.allCases {
                rig.permissions.set(kind, denied.contains(kind) ? .denied : .granted)
            }
        }

        // What a finished setup answers a list or apps request with.
        static func answer(to request: Message) -> Message {
            request == .listRequest(1) ? .listReply(1, windows) : .appsReply(1, apps)
        }

        // MARK: - Refusing

        @Test(
            "every window request is refused until setup is finished", arguments: requests,
            unfinished)
        func refusedUntilFinished(request: Message, setup: UnfinishedSetup) async {
            let rig = Self.rig([request], denied: setup.denied)

            await rig.session.run()

            #expect(
                rig.connection.sent == [.hello(.current), Self.setupNeeded(Self.key(of: request))])
            #expect(
                rig.log.events == [.started, .permissionMissing(setup.asked), .ended(.peerClosed)])
            #expect(rig.catalog.callCount == 0)
            #expect(rig.reader.requested.isEmpty)
            #expect(rig.capture.started.isEmpty)
            #expect(rig.scanner.callCount == 0)
            #expect(rig.launcher.opened.isEmpty)
        }

        // The list is answered from a session task, so it goes last: every
        // request ahead of it is answered, or goes ahead, first.
        @Test("a finished setup serves every request")
        func finishedServes() async {
            let rig = Self.rig(
                [.appsRequest(2), .show(Rig.pane), .launch(3, Launch.notes), .listRequest(1)],
                then: .staysOpen)
            async let served: Void = rig.session.run()

            await rig.launcher.waitForOpens(1)
            await rig.connection.waitForSent { $0.count == 3 }
            rig.connection.hangUp()
            await served

            #expect(
                rig.connection.sent == [
                    .hello(.current), .appsReply(2, Self.apps), .listReply(1, Self.windows),
                ])
            #expect(rig.capture.started.map(\.windowID) == [42])
            #expect(rig.launcher.opened == [Fixtures.notesBundle.url])
            #expect(
                rig.log.events == [
                    .started, .sharing(windowID: 42), .stoppedSharing(windowID: 42),
                    .ended(.peerClosed),
                ])
        }

        // Viewing is a switch in the menu, not setup.
        @Test(
            "remote viewing off wins over setup for show and launch",
            arguments: [Message.show(Rig.pane), .launch(1, Launch.notes)], unfinished)
        func viewingOffFirst(request: Message, setup: UnfinishedSetup) async {
            let rig = Self.rig([request], denied: setup.denied, remoteViewing: .disallowed)

            await rig.session.run()

            #expect(
                rig.connection.sent == [
                    .hello(.current),
                    .error(SessionReplies.remoteViewingOff.keyed(Self.key(of: request))),
                ])
            #expect(rig.log.events == [.started, .ended(.peerClosed)])
            #expect(rig.catalog.callCount == 0)
            #expect(rig.capture.started.isEmpty)
            #expect(rig.scanner.callCount == 0)
            #expect(rig.launcher.opened.isEmpty)
        }

        // MARK: - Permissions read per request

        @Test(
            "a permission granted between requests counts from the next request",
            arguments: [Message.listRequest(1), .appsRequest(1)], PermissionKind.allCases)
        func grantCounts(request: Message, kind: PermissionKind) async {
            let rig = Self.rig([request], then: .staysOpen, denied: [kind])
            async let served: Void = rig.session.run()
            await rig.connection.waitForSent { $0.count == 2 }

            rig.permissions.set(kind, .granted)
            rig.connection.push(request)
            await rig.connection.waitForSent { $0.count == 3 }
            rig.connection.hangUp()
            await served

            #expect(
                rig.connection.sent == [
                    .hello(.current), Self.setupNeeded(Self.key(of: request)),
                    Self.answer(to: request),
                ])
        }

        @Test(
            "a permission revoked between requests counts from the next request",
            arguments: [Message.listRequest(1), .appsRequest(1)], PermissionKind.allCases)
        func revokeCounts(request: Message, kind: PermissionKind) async {
            let rig = Self.rig([request], then: .staysOpen)
            async let served: Void = rig.session.run()
            await rig.connection.waitForSent { $0.count == 2 }

            rig.permissions.set(kind, .denied)
            rig.connection.push(request)
            await rig.connection.waitForSent { $0.count == 3 }
            rig.connection.hangUp()
            await served

            #expect(
                rig.connection.sent == [
                    .hello(.current), Self.answer(to: request),
                    Self.setupNeeded(Self.key(of: request)),
                ])
            #expect(rig.log.events == [.started, .permissionMissing(kind), .ended(.peerClosed)])
        }

        // MARK: - Bringing setup forward

        // The picker asks every 2 seconds: setup comes forward once per run,
        // and a request served starts the next run.
        @Test("a run of setup refusals brings setup forward once", arguments: unfinished)
        func forwardOncePerRun(setup: UnfinishedSetup) async {
            let rig = Self.rig(
                [.listRequest(1), .show(Rig.pane), .appsRequest(2)], then: .staysOpen,
                denied: setup.denied)
            async let served: Void = rig.session.run()
            await rig.connection.waitForSent { $0.count == 4 }

            Self.deny([], in: rig)
            rig.connection.push(.listRequest(3))
            await rig.connection.waitForSent { $0.count == 5 }
            Self.deny(setup.denied, in: rig)
            rig.connection.push(.listRequest(4))
            await rig.connection.waitForSent { $0.count == 6 }
            rig.connection.hangUp()
            await served

            let refusals = [
                Self.setupNeeded(.request(1)), Self.setupNeeded(.window(42)),
                Self.setupNeeded(.request(2)),
            ]
            #expect(
                rig.connection.sent
                    == [.hello(.current)] + refusals + [
                        .listReply(3, Self.windows), Self.setupNeeded(.request(4)),
                    ])
            #expect(
                rig.log.events == [
                    .started, .permissionMissing(setup.asked), .permissionMissing(setup.asked),
                    .ended(.peerClosed),
                ])
        }

        // MARK: - Input

        // The held key and button are released before the capture stops:
        // the stream's stop sees them posted, and so does the test once the
        // refusal is sent. The log shows the share stopped before setup was
        // asked for. The refused down is never posted, and input that
        // follows finds no share and is dropped.
        @Test("input while setup is unfinished stops the share", arguments: PermissionKind.allCases)
        func inputStopsShare(revoked: PermissionKind) async throws {
            let rig = Self.rig(
                [.show(Rig.pane), .input(Fixtures.keyDown(0, "a")), Input.press()],
                then: .staysOpen)
            async let served: Void = rig.session.run()
            await rig.poster.waitForPosts(3)
            let postedAtStop = WaitableList<[PostedInput]>()
            try rig.firstStart().stream.onStop { [poster = rig.poster] in
                postedAtStop.append(poster.posted)
            }

            rig.permissions.set(revoked, .denied)
            rig.connection.push(.input(Fixtures.keyDown(11, "b")))
            await rig.connection.waitForSent { $0.count == 2 }
            let postedAtRefusal = rig.poster.posted
            rig.connection.push(.input(Fixtures.keyUp(11)))
            rig.connection.hangUp()
            await served

            let held = [
                Fixtures.postedKey(.down, 0, "a"), Fixtures.postedMove(to: Input.middle),
                Fixtures.postedMouse(.down, .left, at: Input.middle, clickCount: 1),
            ]
            let released = [
                Fixtures.postedMouse(.up, .left, at: Input.middle, clickCount: 1),
                Fixtures.postedKey(.up, 0),
            ]
            #expect(postedAtStop.elements == [held + released])
            #expect(postedAtRefusal == held + released)
            #expect(rig.poster.posted == held + released)
            #expect(rig.connection.sent == [.hello(.current), Self.setupNeeded(.window(42))])
            #expect(try rig.firstStart().stream.stopCount == 1)
            #expect(
                rig.log.events == [
                    .started, .sharing(windowID: 42), .stoppedSharing(windowID: 42),
                    .permissionMissing(revoked), .ended(.peerClosed),
                ])
        }
    }
}

extension AppSessionTests {
    // Setup unfinished: the permissions denied, and the one setup is asked
    // for, Screen Recording before Accessibility.
    struct UnfinishedSetup: Sendable {
        let denied: Set<PermissionKind>
        let asked: PermissionKind
    }
}
