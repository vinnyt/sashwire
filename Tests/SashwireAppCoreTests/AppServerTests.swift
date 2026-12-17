import SashwireAppCore
import SashwireCore
import SashwireTestSupport
import Testing

// Claiming Sashwire's socket, and serving the CLIs that connect to it.
@Suite("App server", .timeLimit(.minutes(1)))
struct AppServerTests {
    typealias Fixtures = AppCoreFixtures

    // The kind of claim, for comparing: a claim's listener isn't Equatable.
    enum ClaimKind: Equatable {
        case claimed
        case anotherSashwireRunning
        case heldByOtherProgram
        case setupFailed
    }

    // A server with a fake on every seam. `counts` holds every count of
    // connected CLIs its activity reported, in order.
    struct Rig {
        let log = RecordingLog()
        let counts = WaitableList<Int>()
        let activity: SessionActivity
        let sleeper: FakePollSleeper
        let server: AppServer

        init(sleeper: FakePollSleeper = FakePollSleeper(.immediate)) {
            self.sleeper = sleeper
            activity = SessionActivity { [counts] count in counts.append(count) }
            let dependencies = SessionDependencies(
                catalog: FakeCatalog([Fixtures.w42]),
                reader: FakeReader([]),
                resizer: FakeResizer(),
                capture: FakeCapture(),
                backdrops: FakeBackdrops(),
                permissions: FakePermissions(),
                settings: FakeSettings(),
                registry: ShareRegistry { _ in },
                log: log,
                policy: PeerPolicy(ownerUID: 501),
                ownBundleID: Fixtures.ownBundleID,
                sleeper: sleeper,
                input: InputDependencies(
                    poster: FakePoster(), focus: FakeFocus(states: []),
                    sleeper: FakePollSleeper(.immediate), clock: FakeInputClock()),
                launching: LaunchDependencies(
                    scanner: FakeAppScanner([]), launcher: FakeLauncher(.fails)),
                places: FakePlaces(),
                bringing: FakeBringing()
            )
            server = AppServer(
                dependencies: dependencies, serverPolicy: ServerPolicy(ownerUID: 501),
                activity: activity)
        }
    }

    // MARK: - Claiming the socket

    @Test("a free socket is claimed, with the binder's listener")
    func claimsFreeSocket() async {
        let rig = Rig()
        let listener = FakeListener()

        let claim = await rig.server.claim(using: FakeBinder(listener))

        guard case .claimed(let claimed) = claim else {
            Issue.record("claim was \(Self.kind(claim))")
            return
        }
        #expect((claimed as? FakeListener) === listener)
        #expect(rig.log.events.isEmpty)
    }

    @Test("a socket that another Sashwire.app of this user serves on isn't served")
    func anotherSashwireRunning() async {
        let rig = Rig()
        let facts = ServerFacts(uid: 501, signature: .satisfiesRequirement)

        let claim = await rig.server.claim(using: FakeBinder(failure: .liveListener(facts)))

        #expect(Self.kind(claim) == .anotherSashwireRunning)
        #expect(rig.log.events.isEmpty)
    }

    @Test(
        "a socket held by another program is reported and never served",
        arguments: [
            ServerFacts(
                uid: 501,
                signature: .failsRequirement(
                    teamID: "ABCDE12345", identifier: "org.vinnyt.sashwire")),
            ServerFacts(uid: 501, signature: .unsigned),
            nil,
            ServerFacts(uid: 0, signature: .satisfiesRequirement),
        ])
    func impostorDetected(facts: ServerFacts?) async {
        let rig = Rig()
        let binder = FakeBinder(failure: .liveListener(facts))

        let claim = await rig.server.claim(using: binder)

        #expect(Self.kind(claim) == .heldByOtherProgram)
        #expect(rig.log.events == [.socketHeldByOtherProgram])
        #expect(binder.bindCount == 1)
    }

    @Test("a socket that can't be set up is reported")
    func setupFailure() async {
        let rig = Rig()

        let claim = await rig.server.claim(using: FakeBinder(failure: .setupFailed))

        #expect(Self.kind(claim) == .setupFailed)
        #expect(rig.log.events == [.socketSetupFailed])
    }

    // MARK: - Serving

    @Test("each connecting CLI gets its own session, running at the same time")
    func serveRunsSessionsConcurrently() async {
        let rig = Rig()
        let first = Self.openConnection()
        let second = Self.openConnection()
        let listener = FakeListener([Self.peer(first), Self.peer(second)], then: .waits)

        let serving = Task { await rig.server.serve(listener) }
        await first.waitForSent { $0.contains(.hello(.current)) }
        await second.waitForSent { $0.contains(.hello(.current)) }

        #expect(first.closeCount == 0)
        #expect(second.closeCount == 0)
        listener.stopAccepting()
        await serving.value
    }

    @Test("a CLI whose credentials can't be read is refused; the next is still served")
    func credentialFailureClosesOnlyThatConnection() async {
        let rig = Rig()
        let unreadable = Self.openConnection()
        let next = Self.openConnection()
        let listener = FakeListener(
            [.peer(IncomingPeer(connection: unreadable, verifier: nil)), Self.peer(next)],
            then: .waits)

        let serving = Task { await rig.server.serve(listener) }
        await unreadable.waitForClose()
        await next.waitForSent { $0.contains(.hello(.current)) }

        let reason = ErrorReply(code: .notAllowed, message: PeerDenial.unverifiable.message)
        #expect(unreadable.sent == [.hello(.current), .error(reason)])
        #expect(unreadable.receiveCount == 0)
        #expect(rig.log.events.contains(.denied(.unverifiable)))
        #expect(next.closeCount == 0)
        listener.stopAccepting()
        await serving.value
    }

    @Test("a failed accept is logged, then the server waits and accepts again")
    func transientErrorContinues() async {
        let rig = Rig()
        let connection = Self.openConnection()
        let listener = FakeListener([.failure(.transient), Self.peer(connection)], then: .waits)

        let serving = Task { await rig.server.serve(listener) }
        await connection.waitForSent { $0.contains(.hello(.current)) }

        #expect(rig.log.events.first == .acceptFailed)
        #expect(rig.sleeper.recorded == [AppServer.acceptBackoff])
        listener.stopAccepting()
        await serving.value
    }

    @Test("an accept that keeps failing backs off every time, and stops when its wait does")
    func persistentFailureBacksOff() async {
        let sleeps = 3
        let rig = Rig(sleeper: FakePollSleeper(.immediate, limit: sleeps))
        let listener = FakeListener(then: .failsTransiently)

        await rig.server.serve(listener)

        // The sleep after the last allowed one throws, as a cancelled one
        // does.
        let attempts = sleeps + 1
        #expect(rig.sleeper.recorded == Array(repeating: AppServer.acceptBackoff, count: attempts))
        #expect(rig.log.events == Array(repeating: .acceptFailed, count: attempts))
        #expect(listener.closeCount == 1)
    }

    @Test("serving ends when the listener closes, which is then closed once")
    func closedListenerEndsServe() async {
        let rig = Rig()
        let listener = FakeListener()

        await rig.server.serve(listener)

        #expect(listener.closeCount == 1)
        #expect(rig.log.events.isEmpty)
    }

    // The CLI's read ignores cancellation, as a socket read does: only the
    // session closing its connection ends it.
    @Test("when serving ends, every running session is stopped before it returns")
    func closedListenerStopsSessions() async {
        let rig = Rig()
        let connection = Self.openConnection(waiting: .ignoresCancellation)
        let listener = FakeListener([Self.peer(connection)], then: .waits)

        let serving = Task { await rig.server.serve(listener) }
        await connection.waitForSent { $0.contains(.hello(.current)) }
        listener.stopAccepting()
        await serving.value

        #expect(connection.closeCount == 1)
        #expect(rig.log.events == [.started, .ended(.cancelled)])
        #expect(listener.closeCount == 1)
    }

    @Test("cancelling the server closes the listener once and stops every session")
    func cancellingServeClosesListener() async {
        let rig = Rig()
        let connection = Self.openConnection(waiting: .ignoresCancellation)
        let listener = FakeListener([Self.peer(connection)], then: .waits)

        let serving = Task { await rig.server.serve(listener) }
        await connection.waitForSent { $0.contains(.hello(.current)) }
        serving.cancel()
        await serving.value

        #expect(listener.closeCount == 1)
        #expect(connection.closeCount == 1)
        #expect(rig.log.events == [.started, .ended(.cancelled)])
    }

    // MARK: - Counting connected CLIs

    @Test("a connected CLI counts until its session ends")
    func countsConnectedCLIs() async {
        let rig = Rig()
        let leaving = Self.openConnection()
        let staying = Self.openConnection()
        let listener = FakeListener([Self.peer(leaving), Self.peer(staying)], then: .waits)

        let serving = Task { await rig.server.serve(listener) }
        await leaving.waitForSent { $0.contains(.hello(.current)) }
        await staying.waitForSent { $0.contains(.hello(.current)) }
        leaving.hangUp()
        await rig.counts.wait(forCount: 3)

        #expect(rig.counts.elements == [1, 2, 1])
        #expect(rig.activity.count() == 1)
        listener.stopAccepting()
        await serving.value
        #expect(rig.counts.elements == [1, 2, 1, 0])
        #expect(rig.activity.count() == 0)
    }

    @Test("a peer refused by the checks counts only while it is checked")
    func refusedPeerCountsWhileChecked() async {
        let rig = Rig()
        let refused = Self.openConnection()
        let otherUser = PeerFacts(
            uid: 502, signature: .satisfiesRequirement, runtime: .hardened,
            ancestors: SessionRig.allowedFacts.ancestors)
        let listener = FakeListener(
            [.peer(IncomingPeer(connection: refused, verifier: FakeVerifier(.facts(otherUser))))],
            then: .waits)

        let serving = Task { await rig.server.serve(listener) }
        await rig.counts.wait(forCount: 2)

        #expect(rig.counts.elements == [1, 0])
        #expect(rig.log.events == [.denied(.otherUser(uid: 502))])
        listener.stopAccepting()
        await serving.value
        #expect(rig.counts.elements == [1, 0])
    }

    // MARK: - Helpers

    // A CLI that sends `hello`, then stays connected; its reads treat
    // cancellation as `waiting` says.
    static func openConnection(waiting: FakeConnection.Waiting = .cancellable) -> FakeConnection {
        FakeConnection([.message(.hello(.current))], then: .staysOpen, waiting: waiting)
    }

    // `connection`, from a CLI that passes the peer checks.
    static func peer(_ connection: FakeConnection) -> FakeListener.Accept {
        .peer(
            IncomingPeer(
                connection: connection, verifier: FakeVerifier(.facts(SessionRig.allowedFacts))))
    }

    static func kind(_ claim: SocketClaim) -> ClaimKind {
        switch claim {
        case .claimed: .claimed
        case .anotherSashwireRunning: .anotherSashwireRunning
        case .heldByOtherProgram: .heldByOtherProgram
        case .setupFailed: .setupFailed
        }
    }
}
