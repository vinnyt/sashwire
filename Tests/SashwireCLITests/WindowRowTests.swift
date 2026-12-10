import SashwireCore
import Testing

@testable import SashwireCLI

@Suite("window rows")
struct WindowRowTests {
    private let notes = AppFixtures.app(
        "Notes",
        windows: [AppFixtures.window(7, "Groceries"), AppFixtures.window(8, "Work log")]
    )

    @Test("window rows keep list order and match name or title")
    func windowRows() {
        let rows = WindowRow.rows([notes, AppFixtures.safari])

        #expect(rows.map(\.key) == [.window(7), .window(8), .window(42)])
        #expect(rows.first == .window(ResolvedWindow(app: notes, window: notes.windows[0])))
        #expect(rows.map { $0.matches("NOTES") } == [true, true, false])
        #expect(rows.map { $0.matches("grocer") } == [true, false, false])
        #expect(rows.map { $0.matches("") } == [true, true, true])
    }

    @Test("an app without windows adds no rows")
    func noWindows() {
        #expect(WindowRow.rows([AppFixtures.app("Finder", windows: [])]).isEmpty)
    }

    @Test("the Launch… row has its own key and matches any filter")
    func launchRow() {
        #expect(WindowRow.launch.key == .launch)
        #expect(WindowRow.launch.matches("anything"))
    }
}
