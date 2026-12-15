import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias Flow = LaunchListFlowTests

extension LaunchListFlowTests {
    // The launch list while setup at the Mac is unfinished: the app
    // refuses its apps request with `.permissionMissing` (`ShowRig.refusal`),
    // and the list asks again, as the window list does, until the apps come.
    @Suite("Launch list flow: setup unfinished", .timeLimit(.minutes(1)))
    struct Setup {
        @Test(
            "a setup refusal of the apps asks again every 2 s; the apps are listed once they come")
        func asksUntilListed() async throws {
            let fake = FakeLink([], then: .staysOpen)
            let terminal = FakeTerminal(.size(ShowRig.fullSize))
            let sleeper = FakeSleeper(.stepped)
            let (flow, start) = PickerRig.steps(over: fake, in: terminal, sleeper: sleeper)
            var state = start
            try await flow.openLaunchList(&state)

            try await flow.handleServerMessage(.error(ShowRig.refusal.keyed(.request(1))), &state)
            // The ticker's first sleep.
            await sleeper.waitForParks(1)
            await flow.handleTick(state.tickToken, &state)
            try await flow.handleServerMessage(.error(ShowRig.refusal.keyed(.request(2))), &state)
            await flow.handleTick(state.tickToken, &state)
            try await flow.handleServerMessage(.appsReply(3, Flow.installed), &state)
            // Listed, it asks no more.
            await flow.handleTick(state.tickToken, &state)

            #expect(sleeper.recorded == [WindowPicker.refreshInterval])
            #expect(state.launcher?.status == .listed)
            #expect(terminal.written.last == Data(Flow.screen(Flow.listed).utf8))
            #expect(
                await Flow.sent(fake, state) == [.appsRequest(1), .appsRequest(2), .appsRequest(3)])
            flow.stopTicker(&state)
        }

        // An older app can't list its apps at all: asking again won't help.
        @Test("a refusal of the apps for any other reason asks no more")
        func otherRefusalStops() async throws {
            let unsupported = ErrorReply(
                code: .unsupported, message: "Not in this version.", key: .request(1))
            let (flow, start) = PickerRig.steps()
            var state = start
            try await flow.openLaunchList(&state)

            try await flow.handleServerMessage(.error(unsupported), &state)

            #expect(state.ticker == nil)
            #expect(state.launcher?.status == .refused(unsupported.message))
        }
    }
}
