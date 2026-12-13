import SashwireCore
import Testing

@testable import SashwireCLI

// Each pane's need of ticks, served by one ticker at the fastest need.
@Suite("Tick schedule")
struct TickScheduleTests {
    static let one = PaneID(1)
    static let two = PaneID(2)

    @Test("one need: the ticker runs at it and the pane is due every tick")
    func oneNeed() {
        var schedule = TickSchedule()
        schedule.need(.seconds(2), for: Self.one)

        let ticks = (1...3).map { _ in schedule.tick() }

        #expect(schedule.interval == .seconds(2))
        #expect(schedule.need(of: Self.one) == .seconds(2))
        #expect(ticks == [[Self.one], [Self.one], [Self.one]])
    }

    @Test("panes at 2 s and 3 s: the ticker runs at 2 s, the 3 s pane due at 4, 6, 10 and 12 s")
    func twoPaces() {
        var schedule = TickSchedule()
        schedule.need(.seconds(3), for: Self.two)
        schedule.need(.seconds(2), for: Self.one)

        // Ticks at 2, 4, 6, 8, 10 and 12 s.
        let ticks = (1...6).map { _ in schedule.tick() }

        #expect(schedule.interval == .seconds(2))
        let both = [Self.one, Self.two]
        #expect(ticks == [[Self.one], both, both, [Self.one], both, both])
    }

    @Test("a follow at 250 ms with a hint at 3 s: the hint is due every 12th tick")
    func followAndHint() {
        var schedule = TickSchedule()
        schedule.need(WindowFollow.interval, for: Self.one)
        schedule.need(ShownWindow.hintInterval, for: Self.two)

        let ticks = (1...24).map { _ in schedule.tick() }

        #expect(schedule.interval == WindowFollow.interval)
        #expect(ticks.allSatisfy { $0.first == Self.one })
        let hints = ticks.indices.filter { ticks[$0].contains(Self.two) }.map { $0 + 1 }
        #expect(hints == [12, 24])
    }

    @Test("setting a need resets that pane's time; dropping the last stops the ticker")
    func resetAndDrop() {
        var schedule = TickSchedule()
        schedule.need(.seconds(2), for: Self.one)
        schedule.need(.seconds(3), for: Self.two)
        let first = schedule.tick()

        // Pane 2 had 2 s of its 3: set again, it starts from 0.
        schedule.need(.seconds(3), for: Self.two)
        let second = schedule.tick()
        schedule.drop(Self.one)
        let alone = schedule.interval
        schedule.drop(Self.two)

        #expect(first == [Self.one])
        #expect(second == [Self.one])
        #expect(alone == .seconds(3))
        #expect(schedule.need(of: Self.two) == nil)
        #expect(schedule.interval == nil)
        #expect(schedule.tick().isEmpty)
    }
}
