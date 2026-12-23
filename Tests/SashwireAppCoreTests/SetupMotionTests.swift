import Testing

@testable import SashwireAppCore

@Suite("Setup motion")
struct SetupMotionTests {
    // Every hundredth of a movement that takes one second.
    private static let progress = (0...100).map {
        SetupMotion.progress(after: Double($0) / 100, of: 1)
    }

    @Test("a movement starts at its start, ends at its end and never turns back")
    func movesOneWay() {
        #expect(Self.progress.first == 0)
        #expect(Self.progress.last == 1)
        #expect(zip(Self.progress, Self.progress.dropFirst()).allSatisfy { $0 < $1 })
    }

    @Test("a movement sets off gently, is half done early and settles slowly")
    func settles() {
        let steps = zip(Self.progress, Self.progress.dropFirst()).map { $1 - $0 }

        #expect(steps[0] < 0.005)
        #expect(Self.progress[50] > 0.8)
        #expect(steps[99] < 0.005)
    }

    @Test("before and after its time, a movement stays at its ends")
    func staysAtEnds() {
        #expect(SetupMotion.progress(after: -1, of: 0.5) == 0)
        #expect(SetupMotion.progress(after: 2, of: 0.5) == 1)
        #expect(SetupMotion.progress(after: 0, of: 0) == 1)
    }

    // Otherwise a card that changes in place would blink.
    @Test("a card turning into another always adds up to one whole card")
    func turningAddsUp() {
        for step in 0...12 {
            let time = Double(step) * 0.05
            let sum =
                SetupFade.turningFrom.opacity(after: time)
                + SetupFade.turningInto.opacity(after: time)
            #expect(abs(sum - 1) < 0.0001)
        }
        #expect(SetupFade.turningInto.opacity(after: 0) == 0)
    }

    @Test("a part that is new shows only once the old ones are gone")
    func arrivesAfterLeaving() {
        #expect(SetupFade.leaving.opacity(after: 0) == 1)
        #expect(SetupFade.leaving.opacity(after: 0.2) == 0)
        #expect(SetupFade.arriving.opacity(after: 0.2) == 0)
    }

    @Test(
        "every fade ends with the movement",
        arguments: zip(
            [SetupFade.turningFrom, .turningInto, .leaving, .arriving], [0.0, 1, 0, 1]))
    func fadesEnd(fade: SetupFade, opacity: Double) {
        #expect(fade.opacity(after: SetupMotion.duration) == opacity)
    }
}
