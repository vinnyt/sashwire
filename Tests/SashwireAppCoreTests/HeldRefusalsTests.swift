import SashwireAppCore
import Testing

@Suite("Held refusals")
struct HeldRefusalsTests {
    @Test("8 places by default")
    func defaultLimit() {
        let holds = HeldRefusals()

        let taken = (0..<9).map { _ in holds.take() }

        #expect(taken == Array(repeating: true, count: 8) + [false])
    }

    @Test("a place given back can be taken again")
    func releaseFrees() {
        let holds = HeldRefusals(limit: 1)
        #expect(holds.take())
        #expect(!holds.take())

        holds.release()

        #expect(holds.take())
    }
}
