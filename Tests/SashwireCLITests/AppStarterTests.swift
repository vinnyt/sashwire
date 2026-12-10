import SashwireTestSupport
import Testing

@testable import SashwireCLI

@Suite("App starter")
struct AppStarterTests {
    private static let helperPath = "/Users/v/Applications/Sashwire.app/Contents/Helpers/sashwire"

    @Test("the first command that exits 0 starts the app")
    func firstCommandStarts() async {
        let runner = FakeRunner([0])

        let result = await AppStarter(runner: runner).start(resolvedExecutable: Self.helperPath)

        #expect(result == .started)
        #expect(
            runner.commands == [["/usr/bin/open", "-g", "/Users/v/Applications/Sashwire.app"]])
    }

    @Test("a failed command falls back to the next one")
    func fallsBack() async {
        let runner = FakeRunner([1, 0])

        let result = await AppStarter(runner: runner).start(resolvedExecutable: Self.helperPath)

        #expect(result == .started)
        #expect(runner.commands == LaunchPlan.commands(resolvedExecutable: Self.helperPath))
    }

    @Test("the start fails when every command fails")
    func allFail() async {
        let runner = FakeRunner([1, 1])

        let result = await AppStarter(runner: runner).start(resolvedExecutable: Self.helperPath)

        #expect(result == .failed)
        #expect(runner.commands.count == 2)
    }
}
