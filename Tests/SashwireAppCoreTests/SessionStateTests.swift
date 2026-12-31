import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

// What a session keeps while it runs: it must not grow with every share.
@Suite("Session state", .timeLimit(.minutes(1)))
struct SessionStateTests {
    @Test("a share's tasks are let go once they return, so shares that come and go add none")
    func finishedWorkersAreDropped() async throws {
        let state = SessionState(
            connection: FakeConnection([]), registry: ShareRegistry { _ in }, log: RecordingLog())
        for id in UInt64(1)...3 {
            _ = await state.install(Self.share(id, of: 42)) { _ in [{}, {}] }
            let installed = try #require(await state.take(.share(id)))
            for worker in installed.workers {
                await worker.value
            }
        }

        #expect(await state.workerCount == 0)
    }

    // A resize that found the share before its stop took it asks for a
    // fit while the stop waits for the capture to stop.
    @Test("a fit asked for while the share stops never touches the window")
    func noFitWhileStopping() async {
        let resizer = FakeResizer(window: WindowFitterTests.original)
        let stream = FakeStream(stops: .held)
        let (sink, _) = FrameSink.make()
        let wakeup = TrackerWakeup()
        let share = ActiveShare(
            id: 1, windowID: 42, appPID: 100, bundleID: "com.apple.Safari", appName: "Safari",
            stream: stream, sink: sink, wakeup: wakeup,
            input: InjectorRig().injector, picture: SharePicture(backdrops: FakeBackdrops()),
            fitter: WindowFitterTests.fitter(resizer, wakeup: wakeup), bringer: Self.bringer(),
            pane: WindowFitterTests.pane)
        async let stopped: Void = share.stop(
            registry: ShareRegistry { _ in }, log: RecordingLog())
        await stream.stopGate.waitForArrivals(1)

        await share.fitter.fit(to: WindowFitterTests.pane)
        stream.stopGate.release()
        await stopped

        #expect(resizer.targets.isEmpty)
    }

    // MARK: - Several shares

    @Test("shares of two windows are both kept, and taking one leaves the other")
    func twoWindowsKept() async {
        let state = Self.state()
        _ = await state.install(Self.share(1, of: 42)) { _ in [] }
        _ = await state.install(Self.share(2, of: 43)) { _ in [] }

        #expect(await state.share(of: 42)?.id == 1)
        #expect(await state.share(of: 43)?.id == 2)
        #expect(await state.take(.window(42))?.id == 1)
        #expect(await state.share(of: 42) == nil)
        #expect(await state.share(of: 43)?.id == 2)
    }

    // Defensive: `ShareController.show(_:)` sends a show of a window the
    // session shares to that share's resize first.
    @Test("a second share of a window the session shares comes back to be stopped")
    func secondShareOfWindowRefused() async {
        let state = Self.state()
        let started = WaitableList<UInt64>()
        _ = await state.install(Self.share(1, of: 42)) { _ in [] }

        let refused = await state.install(Self.share(2, of: 42)) { share in
            started.append(share.id)
            return []
        }

        #expect(refused?.id == 2)
        #expect(started.elements.isEmpty)
        #expect(await state.share(of: 42)?.id == 1)
    }

    // A capture that started as the session began ending, after its show
    // found the session going on.
    @Test("once the session is ending, a share installed comes back to be stopped")
    func installWhileEnding() async {
        let state = Self.state()
        await state.finish(.peerClosed)

        let refused = await state.install(Self.share(1, of: 42)) { _ in [] }

        #expect(refused?.id == 1)
        #expect(await state.share(of: 42) == nil)
    }

    // Each stop waits at its stream's gate: both arrive before either is
    // let through, so neither waits for the other.
    @Test("the session ending stops every share side by side")
    func endStopsEveryShare() async {
        let state = Self.state()
        let streamA = FakeStream(stops: .held)
        let streamB = FakeStream(stops: .held)
        _ = await state.install(Self.share(1, of: 42, streaming: streamA)) { _ in [] }
        _ = await state.install(Self.share(2, of: 43, streaming: streamB)) { _ in [] }

        async let ended: Void = state.finish(.peerClosed)
        await streamA.stopGate.waitForArrivals(1)
        await streamB.stopGate.waitForArrivals(1)
        streamA.stopGate.release()
        streamB.stopGate.release()
        await ended

        #expect(streamA.stopCount == 1)
        #expect(streamB.stopCount == 1)
    }

    // MARK: - Launches

    @Test("one launch runs at a time; another can start once it has returned")
    func oneLaunchAtATime() async {
        let state = Self.state()
        let gate = Gate(.held)
        let runs = WaitableList<Int>()

        let first = await state.startLaunch(
            {
                runs.append(1)
                await gate.pass()
                return nil
            }, answer: Self.unanswered)
        let second = await state.startLaunch(
            {
                runs.append(2)
                return nil
            }, answer: Self.unanswered)
        gate.release()
        await state.drain()
        let third = await state.startLaunch(
            {
                runs.append(3)
                return nil
            }, answer: Self.unanswered)
        await state.drain()

        #expect([first, second, third] == [.started, .busy, .started])
        #expect(runs.elements == [1, 3])
        #expect(await state.workerCount == 0)
    }

    // The CLI may send its next launch as soon as it has the answer.
    @Test("a launch stops waiting before its answer goes out, so another can start")
    func freeBeforeAnswer() async {
        let state = Self.state()
        let starts = WaitableList<LaunchStart>()

        _ = await state.startLaunch(
            { Self.answer },
            answer: { _ in
                starts.append(await state.startLaunch({ nil }, answer: Self.unanswered))
            })
        await starts.wait(forCount: 1)
        await state.drain()

        #expect(starts.elements == [.started])
    }

    @Test("once the session is ending, a launch doesn't start")
    func noLaunchWhileEnding() async {
        let state = Self.state()
        let runs = WaitableList<Void>()

        await state.finish(.peerClosed)
        let start = await state.startLaunch(
            {
                runs.append(())
                return nil
            }, answer: Self.unanswered)
        await state.drain()

        #expect(start == .ending)
        #expect(runs.elements.isEmpty)
    }

    @Test("the session ending cancels the launch, and draining waits for it")
    func endCancelsLaunch() async {
        let state = Self.state()
        let gate = Gate(.held)
        let cancelled = WaitableList<Bool>()

        _ = await state.startLaunch(
            {
                await gate.pass()
                cancelled.append(Task.isCancelled)
                return nil
            }, answer: Self.unanswered)
        await gate.waitForArrivals(1)
        await state.finish(.peerClosed)
        await state.drain()

        #expect(cancelled.elements == [true])
        #expect(await state.workerCount == 0)
    }

    // The launch finds its answer as the session ends: the connection is
    // closing, so nothing is sent.
    @Test("a launch whose session is ending sends no answer")
    func noAnswerWhileEnding() async {
        let state = Self.state()
        let gate = Gate(.held)
        let answers = WaitableList<Message>()

        _ = await state.startLaunch(
            {
                await gate.pass()
                return Self.answer
            }, answer: { answers.append($0) })
        await gate.waitForArrivals(1)
        await state.finish(.peerClosed)
        await state.drain()

        #expect(answers.elements.isEmpty)
    }

    // Any answer: these tests don't read it.
    private static let answer = Message.error(SessionReplies.launchBusy)

    // For launches that answer nothing.
    private static let unanswered: @Sendable (Message) async -> Void = { _ in }

    // A session's state with fakes for what it closes and logs.
    private static func state() -> SessionState {
        SessionState(
            connection: FakeConnection([]), registry: ShareRegistry { _ in }, log: RecordingLog())
    }

    // Share `id` of window `windowID`, capturing through `stream`, with an
    // injector, a fitter and a bringer that touch nothing.
    private static func share(
        _ id: UInt64, of windowID: UInt32, streaming stream: FakeStream = FakeStream()
    ) -> ActiveShare {
        let (sink, _) = FrameSink.make()
        let wakeup = TrackerWakeup()
        return ActiveShare(
            id: id, windowID: windowID, appPID: 100, bundleID: "com.apple.Safari",
            appName: "Safari", stream: stream, sink: sink, wakeup: wakeup,
            input: InjectorRig().injector, picture: SharePicture(backdrops: FakeBackdrops()),
            fitter: WindowFitterTests.fitter(FakeResizer(), wakeup: wakeup),
            bringer: Self.bringer(), pane: PixelSize(width: 800, height: 460))
    }

    // A bringer that touches nothing: these shares brought nothing here.
    private static func bringer() -> WindowBringer {
        let dependencies = BringDependencies(
            places: FakePlaces(), bringing: FakeBringing(), reader: FakeReader([.window(nil)]),
            windows: BroughtWindows(), sleeper: FakePollSleeper(.immediate), log: RecordingLog())
        return WindowBringer(using: dependencies)
    }
}
