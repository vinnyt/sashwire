import SashwireCore
import Testing

@testable import SashwireCLI

extension WindowFollowTests {
    @Suite("Window follow: places")
    struct Places {
        @Test("a window that isn't on screen is never followed to")
        func skipsAwayWindows() {
            let first = AppFixtures.window(7, "Groceries")
            let shown = ResolvedWindow(
                app: AppFixtures.app("Notes", windows: [first]), window: first)
            let both = AppFixtures.app(
                "Notes",
                windows: [
                    AppFixtures.window(9, "Docked", at: .dock), AppFixtures.window(10, "Here"),
                ]
            )
            let onlyAway = AppFixtures.app(
                "Notes", windows: [AppFixtures.window(9, "Docked", at: .dock)])

            #expect(WindowFollow.newWindow(after: shown, in: [both])?.window.id == 10)
            #expect(WindowFollow.newWindow(after: shown, in: [onlyAway]) == nil)
        }
    }
}
