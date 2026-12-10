import SashwireCore
import Testing

@testable import SashwireAppCore

// Clicks of one button within 500 ms and 4 points of the last count up to
// three; anything else starts again at one.
@Suite("Click counter")
struct ClickCounterTests {
    private let start = ContinuousClock.now
    private let here = Point(x: 10, y: 10)

    @Test("a first click counts one")
    func firstClickIsOne() {
        var counter = ClickCounter()

        #expect(counter.count(.left, at: here, now: start) == 1)
    }

    @Test("quick clicks in one place count up to three and stay there")
    func quickClicksCountUp() {
        var counter = ClickCounter()

        let counts = (0..<4).map { step in
            counter.count(.left, at: here, now: start + .milliseconds(400 * step))
        }

        #expect(counts == [1, 2, 3, 3])
    }

    @Test("a click just within the interval and the slop still counts on")
    func edgeOfWindowCounts() {
        var counter = ClickCounter()
        _ = counter.count(.left, at: here, now: start)

        let near = Point(x: here.x + ClickCounter.slop, y: here.y)
        let count = counter.count(.left, at: near, now: start + ClickCounter.interval)

        #expect(count == 2)
    }

    @Test("a click after the interval starts again")
    func slowClickStartsOver() {
        var counter = ClickCounter()
        _ = counter.count(.left, at: here, now: start)

        #expect(counter.count(.left, at: here, now: start + .milliseconds(600)) == 1)
    }

    @Test("a click further than the slop starts again")
    func farClickStartsOver() {
        var counter = ClickCounter()
        _ = counter.count(.left, at: here, now: start)

        let away = Point(x: here.x + 5, y: here.y)
        #expect(counter.count(.left, at: away, now: start + .milliseconds(100)) == 1)
    }

    @Test("a click of another button starts again")
    func otherButtonStartsOver() {
        var counter = ClickCounter()
        _ = counter.count(.left, at: here, now: start)

        #expect(counter.count(.right, at: here, now: start + .milliseconds(100)) == 1)
    }
}
