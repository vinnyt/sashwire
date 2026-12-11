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
            let (sink, _) = FrameSink.make()
            let wakeup = TrackerWakeup()
            let fitter = WindowFitter(
                target: FocusTarget(pid: 100, windowID: 42), display: AppCoreFixtures.main,
                resizer: FakeResizer(), wakeup: wakeup)
            let share = ActiveShare(
                id: id, windowID: 42, stream: FakeStream(), sink: sink, wakeup: wakeup,
                input: InjectorRig().injector, picture: SharePicture(backdrops: FakeBackdrops()),
                fitter: fitter, pane: PixelSize(width: 800, height: 460))
            _ = await state.install(share) { _ in [{}, {}] }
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
            id: 1, windowID: 42, stream: stream, sink: sink, wakeup: wakeup,
            input: InjectorRig().injector, picture: SharePicture(backdrops: FakeBackdrops()),
            fitter: WindowFitterTests.fitter(resizer, wakeup: wakeup), pane: WindowFitterTests.pane)
        async let stopped: Void = share.stop(
            registry: ShareRegistry { _ in }, log: RecordingLog())
        await stream.stopGate.waitForArrivals(1)

        await share.fitter.fit(to: WindowFitterTests.pane)
        stream.stopGate.release()
        await stopped

        #expect(resizer.targets.isEmpty)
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
}
