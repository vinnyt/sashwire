import SashwireAppCore
import SashwireCore
import SashwireTestSupport
import Testing

// Two copies racing for the socket, and starting and stopping the server
// as the app launches and quits.
@Suite("App server: races, start and stop", .timeLimit(.minutes(1)))
struct AppServerLifecycleTests {
    typealias Rig = AppServerTests.Rig

    static let sashwire = ServerFacts(uid: 501, signature: .satisfiesRequirement)

    // MARK: - Two copies racing

    @Test("a bind that lost the path to another copy claims again and finds it")
    func lostRaceFindsWinner() async {
        let rig = Rig()
        let binder = FakeBinder(answers: [
            .failure(.pathTaken), .failure(.liveListener(Self.sashwire)),
        ])

        let claim = await rig.server.claim(using: binder)

        #expect(AppServerTests.kind(claim) == .anotherSashwireRunning)
        #expect(binder.bindCount == 2)
        #expect(rig.log.events.isEmpty)
    }

    @Test("a bind that lost the path to a copy that then quit claims it")
    func lostRaceThenClaims() async {
        let rig = Rig()
        let listener = FakeListener()
        let binder = FakeBinder(answers: [.failure(.pathTaken), .success(listener)])

        let claim = await rig.server.claim(using: binder)

        #expect(AppServerTests.kind(claim) == .claimed)
        #expect(binder.bindCount == 2)
    }

    @Test("a path taken again on the second try is held by another program")
    func pathTakenTwice() async {
        let rig = Rig()
        let binder = FakeBinder(failure: .pathTaken)

        let claim = await rig.server.claim(using: binder)

        #expect(AppServerTests.kind(claim) == .heldByOtherProgram)
        #expect(binder.bindCount == 2)
        #expect(rig.log.events == [.socketHeldByOtherProgram])
    }

    // MARK: - Starting

    @Test("starting claims the socket, reports it, then serves the CLIs that connect")
    func startReportsThenServes() async {
        // A stop limit that never passes: stopping returns once serving ends.
        let rig = Rig(sleeper: FakePollSleeper(.never))
        let reports = WaitableList<AppServerTests.ClaimKind>()
        let connection = AppServerTests.openConnection()
        let listener = FakeListener([AppServerTests.peer(connection)], then: .waits)

        rig.server.start(using: FakeBinder(listener)) { claim in
            reports.append(AppServerTests.kind(claim))
        }
        await connection.waitForSent { $0.contains(.hello(.current)) }

        #expect(reports.elements == [.claimed])
        await rig.server.stop(within: AppServer.stopLimit)
        #expect(listener.closeCount == 1)
        #expect(connection.closeCount == 1)
    }

    @Test("starting reports a socket it couldn't claim, and serves nothing")
    func startReportsRefusal() async {
        let rig = Rig()
        let reports = WaitableList<AppServerTests.ClaimKind>()

        rig.server.start(using: FakeBinder(failure: .setupFailed)) { claim in
            reports.append(AppServerTests.kind(claim))
        }
        await reports.wait(forCount: 1)

        #expect(reports.elements == [.setupFailed])
        await rig.server.stop(within: AppServer.stopLimit)
        #expect(rig.log.events == [.socketSetupFailed])
    }

    // MARK: - Stopping

    @Test("stopping waits at most two seconds")
    func stopLimitIsTwoSeconds() {
        #expect(AppServer.stopLimit == .seconds(2))
    }

    @Test("stopping a serving server closes the listener once and ends every session")
    func stopEndsServing() async {
        let rig = Rig(sleeper: FakePollSleeper(.never))
        let connection = AppServerTests.openConnection(waiting: .ignoresCancellation)
        let listener = FakeListener([AppServerTests.peer(connection)], then: .waits)
        rig.server.start(using: FakeBinder(listener)) { _ in }
        await connection.waitForSent { $0.contains(.hello(.current)) }

        await rig.server.stop(within: AppServer.stopLimit)

        #expect(listener.closeCount == 1)
        #expect(connection.closeCount == 1)
        #expect(rig.log.events == [.started, .ended(.cancelled)])
        #expect(rig.sleeper.recorded == [AppServer.stopLimit])
    }

    @Test("a stop during the claim waits for it, then closes what it claimed unreported")
    func stopDuringClaimClosesSocket() async {
        let rig = Rig(sleeper: FakePollSleeper(.never))
        let reports = WaitableList<AppServerTests.ClaimKind>()
        let listener = FakeListener(then: .waits)
        let binder = FakeBinder(listener, binds: .held)
        rig.server.start(using: binder) { claim in
            reports.append(AppServerTests.kind(claim))
        }
        await binder.waitForBindRequests(1)

        let stopping = Task { await rig.server.stop(within: AppServer.stopLimit) }
        // The bind answers only once the stop has cancelled the claim.
        await binder.waitForCancelledBinds(1)
        binder.releaseBinds()
        await stopping.value

        #expect(listener.closeCount == 1)
        #expect(reports.elements.isEmpty)
    }

    @Test("a stop that outlasts its limit returns; the claim still closes what it claimed")
    func stopIsBounded() async {
        let rig = Rig(sleeper: FakePollSleeper(.immediate))
        let listener = FakeListener(then: .waits)
        let binder = FakeBinder(listener, binds: .held)
        rig.server.start(using: binder) { _ in }
        await binder.waitForBindRequests(1)

        await rig.server.stop(within: AppServer.stopLimit)

        #expect(listener.closeCount == 0)
        binder.releaseBinds()
        await listener.waitForClose()
        #expect(listener.closeCount == 1)
    }

    @Test("stopping a server that never started returns, and a later start does nothing")
    func stopBeforeStart() async {
        let rig = Rig()
        let binder = FakeBinder(FakeListener())

        await rig.server.stop(within: AppServer.stopLimit)
        rig.server.start(using: binder) { _ in }
        await rig.server.stop(within: AppServer.stopLimit)

        #expect(binder.bindCount == 0)
    }
}
