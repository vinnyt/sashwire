import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

extension SetupCoordinatorTests {
    // Screen Recording takes effect once Sashwire reopens. The window comes
    // back on that step, finished, then moves on to the next one.
    @MainActor
    @Suite("Setup coordinator: back from a reopen", .timeLimit(.minutes(1)))
    struct Return {
        private static let awaiting = SetupRecord(
            deferred: [], progress: .inProgress, awaiting: [.screenRecording])

        // Lets the poll's sleep end, then waits until it sleeps again.
        private static func tick(_ rig: Rig) async {
            rig.sleeper.advance()
            await rig.sleeper.waitForPark()
        }

        @Test("the window comes back on Screen Recording, which says it is on")
        func comesBackOnStep() async {
            let rig = Rig(record: Self.awaiting)

            await rig.coordinator.launched()

            let page = rig.window.presented.last?.page
            #expect(rig.focuses == [.front])
            #expect(page?.current == .screenRecording)
            #expect(
                page?.panel.message
                    == "Screen Recording is on. Sashwire can now show your windows.")
            #expect(page?.panel.buttons.isEmpty == true)
            #expect(page?.notice.isEmpty == true)
            #expect(page?.celebrates == false)
        }

        @Test("a moment later it moves on to the next step, and celebrates once")
        func movesOn() async {
            let rig = Rig(record: Self.awaiting)
            await rig.coordinator.launched()
            await rig.sleeper.waitForPark()
            #expect(rig.sleeper.recorded.last == .milliseconds(1200))

            await Self.tick(rig)

            let page = rig.window.presented.last?.page
            #expect(rig.window.presented.count == 2)
            #expect(page?.current == .remoteLogin)
            #expect(page?.rows.first { $0.step == .screenRecording }?.mark == .done)
            #expect(page?.notice.map(\.headline) == ["Screen Recording is on."])
            #expect(page?.celebrates == true)
            #expect(rig.sleeper.recorded.last == .seconds(1))
        }

        @Test("closing the window meanwhile ends it there")
        func closedMeanwhile() async {
            let rig = Rig(record: Self.awaiting)
            await rig.coordinator.launched()

            rig.window.send(.closed)

            #expect(rig.window.presented.count == 1)
            #expect(rig.memory.load().progress == .idle)
            #expect(rig.memory.load().awaiting.isEmpty)
        }

        // Accessibility needs no reopen, so there is no step to come back
        // to.
        @Test("a launch that finds Accessibility newly on goes straight to the next step")
        func accessibilityGoesStraight() async {
            let record = SetupRecord(deferred: [], progress: .idle, awaiting: [.accessibility])
            let rig = Rig(input: .available, record: record)

            await rig.coordinator.launched()

            #expect(rig.presentedStep == .remoteLogin)
            #expect(rig.window.presented.last?.page.notice.count == 1)
        }
    }
}
