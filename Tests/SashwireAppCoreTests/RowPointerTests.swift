import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

// The ring around Sashwire's row in System Settings. The row is given in
// window-list space on a 900-point screen; the ring goes in AppKit space.
@MainActor
@Suite("Row pointer", .timeLimit(.minutes(1)))
struct RowPointerTests {
    private static let windowID: UInt32 = 440
    private static let page = AppCoreFixtures.rect(400, 100, 500, 500)

    // The ring around the row at y 300: 900 - 300 - 40.
    private static let ringAt300 = FakeRowRing.Place(
        frame: AppCoreFixtures.rect(420, 560, 460, 40), windowID: windowID)

    private let rows = FakeSettingsRows()
    private let ring = FakeRowRing()
    private let sleeper = FakePollSleeper(.stepped)
    private let pointer: RowPointer

    init() {
        pointer = RowPointer(
            pointing: RowPointing(rows: rows, ring: ring, sleeper: sleeper),
            layout: { AppCoreFixtures.layout })
    }

    private static func row(top: Double, _ state: SettingsRow.Switch = .turnedOff) -> SettingsRow {
        SettingsRow(
            frame: AppCoreFixtures.rect(420, top, 460, 40), page: page, state: state,
            windowID: windowID)
    }

    // Starts pointing and waits until the first look at the row is over.
    private func start() async {
        pointer.start()
        await sleeper.waitForParks(1)
    }

    private func look() async {
        sleeper.advance()
        await sleeper.waitForPark()
    }

    @Test("the ring goes around the row, on its window")
    func ringsRow() async {
        rows.set(Self.row(top: 300))

        await start()

        #expect(ring.place == Self.ringAt300)
        #expect(rows.scrolls == 0)
        pointer.stop()
    }

    // 60 times a second, so it keeps up with scrolling.
    @Test("the ring follows the row")
    func followsRow() async {
        rows.set(Self.row(top: 200))
        await start()

        rows.set(Self.row(top: 300))
        await look()

        #expect(ring.place == Self.ringAt300)
        #expect(sleeper.recorded == [.milliseconds(16), .milliseconds(16)])
        pointer.stop()
    }

    @Test("the ring goes once the switch is on, and comes back if it is turned off")
    func hidesOnceOn() async {
        rows.set(Self.row(top: 300))
        await start()

        rows.set(Self.row(top: 300, .turnedOn))
        await look()
        #expect(ring.place == nil)

        rows.set(Self.row(top: 300))
        await look()
        #expect(ring.place == Self.ringAt300)
        pointer.stop()
    }

    @Test("a row scrolled away is brought into view, once")
    func scrollsOnce() async {
        rows.set(Self.row(top: 700), scrolled: Self.row(top: 300))
        await start()
        #expect(ring.place == nil)
        await look()
        #expect(ring.place == Self.ringAt300)

        rows.set(Self.row(top: 580))
        await look()

        #expect(ring.place == nil)
        #expect(rows.scrolls == 1)
        pointer.stop()
    }

    @Test("a row already in view when the page opens is never scrolled to later")
    func neverFightsScrolling() async {
        rows.set(Self.row(top: 300))
        await start()

        rows.set(Self.row(top: 80))
        await look()

        #expect(ring.place == nil)
        #expect(rows.scrolls == 0)
        pointer.stop()
    }

    // Finding the row reads the whole page, so it is looked for less often.
    @Test("while there is no row there is no ring, and looks are half a second apart")
    func noRow() async {
        rows.set(Self.row(top: 300))
        await start()

        rows.set(nil)
        await look()

        #expect(ring.place == nil)
        #expect(sleeper.recorded == [.milliseconds(16), .milliseconds(500)])
        pointer.stop()
    }

    @Test("starting twice looks once")
    func startsOnce() async {
        rows.set(Self.row(top: 300))
        pointer.start()

        await start()

        #expect(rows.reads == 1)
        pointer.stop()
    }

    @Test("stopping takes the ring away and stops looking")
    func stops() async {
        let sleeper = FakePollSleeper(.never)
        let pointer = RowPointer(
            pointing: RowPointing(rows: rows, ring: ring, sleeper: sleeper),
            layout: { AppCoreFixtures.layout })
        rows.set(Self.row(top: 300))
        pointer.start()
        while ring.place == nil, !Task.isCancelled {
            await Task.yield()
        }

        pointer.stop()
        await sleeper.waitForCancellations(1)

        #expect(ring.place == nil)
        #expect(rows.reads == 1)
    }
}
