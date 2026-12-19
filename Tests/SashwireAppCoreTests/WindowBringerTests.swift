import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

// Bringing a window in the Dock, or of a hidden app, onto the Mac's
// screen before it is shared, and sending it back once its last share
// ends. Window 42 is Safari's, of the app with process ID 100.
@Suite("Window bringer", .timeLimit(.minutes(1)))
struct WindowBringerTests {
    typealias Fixtures = AppCoreFixtures

    // The bringer and everything it uses.
    struct Rig {
        let bringer: WindowBringer
        let reader: FakeReader
        let places: FakePlaces
        let bringing: FakeBringing
        let sleeper: FakePollSleeper
        let log: RecordingLog
        let windows: BroughtWindows
    }

    static let docked = Fixtures.window(id: 42, place: .dock)
    static let start = WindowSnapshot(frame: Fixtures.w42.frame, displays: [Fixtures.main])
    static let t42 = FocusTarget(pid: 100, windowID: 42)
    static let notBroughtHere = ErrorReply(
        code: .internal, message: "The window didn't come onto the Mac's screen.")

    // MARK: - Bringing

    @Test("a window on screen is read once and nothing changes")
    func onScreenReadOnce() async throws {
        let rig = Self.bringer(reader: [.window(Self.start)])

        let brought = try await rig.bringer.bring(Fixtures.w42)

        #expect(brought.snapshot == Self.start)
        #expect(brought.change == [])
        #expect(rig.bringing.calls == [])
        #expect(rig.sleeper.recorded == [])
        #expect(rig.reader.requested == [42])
    }

    @Test("a window on screen that isn't found is noSuchWindow")
    func onScreenNotFound() async {
        let rig = Self.bringer(reader: [.window(nil)])

        let reply = await Self.refused(Fixtures.w42, by: rig)

        #expect(reply == SessionReplies.noSuchWindow(42))
        #expect(rig.reader.requested == [42])
    }

    @Test("a read that fails is refused as placing, after sending back")
    func readFails() async {
        let rig = Self.bringer(reader: [.failure(.failed)])

        let reply = await Self.refused(Self.docked, by: rig)

        #expect(reply == SessionReplies.placing(.failed))
        #expect(rig.bringing.calls == [.unminimise(42), .minimise(42)])
    }

    @Test("a window in the Dock is taken out and waited for")
    func dockedWaitedFor() async throws {
        let rig = Self.bringer(reader: [.window(nil), .window(nil), .window(Self.start)])

        let brought = try await rig.bringer.bring(Self.docked)

        #expect(rig.bringing.calls == [.unminimise(42)])
        #expect(brought.change == .unminimised)
        #expect(brought.snapshot == Self.start)
        #expect(rig.sleeper.recorded == [.milliseconds(100), .milliseconds(100)])
    }

    @Test(
        "a hidden app's minimised window is unhidden, then taken out of the Dock, and put back both ways"
    )
    func hiddenAndMinimised() async throws {
        let places = FakePlaces(minimised: [42: .minimised])
        let rig = Self.bringer(reader: [.window(Self.start)], places: places)

        let brought = try await rig.bringer.bring(Fixtures.window(id: 42, place: .hiddenApp))
        #expect(rig.bringing.calls == [.unhide(100), .unminimise(42)])
        #expect(brought.change == [.unhidApp, .unminimised])

        await rig.bringer.leave(Self.t42)
        #expect(rig.bringing.calls == [.unhide(100), .unminimise(42), .minimise(42), .hide(100)])
    }

    @Test("a hidden app's window that isn't minimised is only unhidden")
    func hiddenOnly() async throws {
        let rig = Self.bringer(reader: [.window(Self.start)])

        let brought = try await rig.bringer.bring(Fixtures.window(id: 42, place: .hiddenApp))

        #expect(rig.bringing.calls == [.unhide(100)])
        #expect(brought.change == .unhidApp)
        #expect(rig.places.minimisedReads == [Self.t42])
    }

    // The wait reads once, then 20 more times, 100 ms apart: 2 s.
    @Test("a window that isn't on screen within 2 s is sent back and refused")
    func waitEnds() async {
        let rig = Self.bringer(reader: [.window(nil)])

        let reply = await Self.refused(Self.docked, by: rig)

        #expect(reply == Self.notBroughtHere)
        #expect(rig.bringing.calls == [.unminimise(42), .minimise(42)])
        #expect(rig.sleeper.recorded == Array(repeating: .milliseconds(100), count: 20))
        #expect(rig.reader.requested.count == 21)
        #expect(rig.windows.leave(Self.t42) == [])
    }

    @Test("a step that fails sends back the steps before it")
    func stepFails() async {
        let rig = Self.bringer(
            reader: [.window(Self.start)], places: FakePlaces(minimised: [42: .minimised]),
            bringing: FakeBringing(unminimise: [.failed]))

        let reply = await Self.refused(Fixtures.window(id: 42, place: .hiddenApp), by: rig)

        #expect(reply == Self.notBroughtHere)
        #expect(rig.bringing.calls == [.unhide(100), .unminimise(42), .hide(100)])
        #expect(rig.reader.requested == [])
    }

    @Test("an app that can't be unhidden is refused before anything changes")
    func unhideFails() async {
        let rig = Self.bringer(
            reader: [.window(Self.start)], bringing: FakeBringing(unhide: [.failed]))

        let reply = await Self.refused(Fixtures.window(id: 42, place: .hiddenApp), by: rig)

        #expect(reply == Self.notBroughtHere)
        #expect(rig.bringing.calls == [.unhide(100)])
        #expect(rig.places.minimisedReads == [])
        #expect(rig.reader.requested == [])
    }

    // Task 11 replaces this test.
    @Test("a window on another Space isn't brought here yet")
    func otherSpaceRefused() async {
        let rig = Self.bringer(reader: [.window(Self.start)])

        let reply = await Self.refused(Fixtures.window(id: 42, place: .otherSpace), by: rig)

        #expect(reply == SessionReplies.noSuchWindow(42))
        #expect(rig.bringing.calls == [])
        #expect(rig.reader.requested == [])
    }

    // Review Focus 4.
    @Test("cancelling the wait still sends the window back")
    func cancelledWaitSendsBack() async {
        let rig = Self.bringer(reader: [.window(nil)], sleeper: FakePollSleeper(.stepped))

        let task = Task { () -> ErrorReply? in
            do throws(Refusal) {
                _ = try await rig.bringer.bring(Self.docked)
                return nil
            } catch {
                return error.reply
            }
        }
        await rig.sleeper.waitForPark()
        task.cancel()

        #expect(await task.value == Self.notBroughtHere)
        #expect(rig.bringing.calls == [.unminimise(42), .minimise(42)])
    }

    // MARK: - Sending back

    @Test("the last share's leave sends the window back")
    func lastLeaveSendsBack() async throws {
        let rig = Self.bringer(reader: [.window(Self.start)])
        _ = try await rig.bringer.bring(Self.docked)

        await rig.bringer.leave(Self.t42)

        #expect(rig.bringing.calls == [.unminimise(42), .minimise(42)])
    }

    // Review Focus 3.
    @Test("hiding waits for the last share of any of the app's windows")
    func hideWaitsForAppsLastShare() async throws {
        let rig = Self.bringer(reader: [.window(Self.start)])
        _ = try await rig.bringer.bring(Fixtures.window(id: 43, place: .hiddenApp))
        _ = try await rig.bringer.bring(Fixtures.w42)

        await rig.bringer.leave(FocusTarget(pid: 100, windowID: 43))
        #expect(rig.bringing.calls == [.unhide(100)])

        await rig.bringer.leave(Self.t42)
        #expect(rig.bringing.calls == [.unhide(100), .hide(100)])
    }

    @Test("a share that joins while sending back stops the tries and keeps the change")
    func joinDuringSendBack() async throws {
        let gate = Gate(.held)
        let rig = Self.bringer(
            reader: [.window(Self.start)], bringing: FakeBringing(minimise: [.failed, .succeeded]),
            sleeper: FakePollSleeper(.held(gate)))
        _ = try await rig.bringer.bring(Self.docked)

        let leaving = Task { await rig.bringer.leave(Self.t42) }
        await gate.waitForArrivals(1)
        _ = try await rig.bringer.bring(Fixtures.w42)
        gate.release()
        await leaving.value

        #expect(rig.bringing.calls == [.unminimise(42), .minimise(42)])
        #expect(rig.log.events == [])

        // The second share's: the change was kept for it.
        await rig.bringer.leave(Self.t42)
        #expect(rig.bringing.calls == [.unminimise(42), .minimise(42), .minimise(42)])
    }

    @Test("a send back that keeps failing is logged by window number")
    func sendBackFailsLogged() async throws {
        let rig = Self.bringer(
            reader: [.window(Self.start)], bringing: FakeBringing(minimise: [.failed]))
        _ = try await rig.bringer.bring(Self.docked)

        await rig.bringer.leave(Self.t42)

        #expect(rig.bringing.calls.filter { $0 == .minimise(42) }.count == 3)
        #expect(rig.sleeper.recorded == [.milliseconds(200), .milliseconds(200)])
        #expect(rig.log.events == [.windowNotSentBack(windowID: 42)])
    }

    // MARK: - Helpers

    // A bringer that reads where windows are from `answers`, and the fakes,
    // log and record it uses.
    private static func bringer(
        reader answers: [FakeReader.Answer],
        places: FakePlaces = FakePlaces(),
        bringing: FakeBringing = FakeBringing(),
        sleeper: FakePollSleeper = FakePollSleeper(.immediate)
    ) -> Rig {
        let reader = FakeReader(answers)
        let log = RecordingLog()
        let windows = BroughtWindows()
        let dependencies = BringDependencies(
            places: places, bringing: bringing, reader: reader, windows: windows,
            sleeper: sleeper, log: log)
        return Rig(
            bringer: WindowBringer(using: dependencies), reader: reader, places: places,
            bringing: bringing, sleeper: sleeper, log: log, windows: windows)
    }

    // The reply `rig`'s bringer refuses `window` with; nil when it brings
    // it.
    private static func refused(_ window: CatalogWindow, by rig: Rig) async -> ErrorReply? {
        do throws(Refusal) {
            _ = try await rig.bringer.bring(window)
            return nil
        } catch {
            return error.reply
        }
    }
}
