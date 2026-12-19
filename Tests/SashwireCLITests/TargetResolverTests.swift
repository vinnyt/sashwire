import SashwireCore
import Testing

@testable import SashwireCLI

@Suite("show target resolution")
struct TargetResolverTests {
    private let apps = [AppFixtures.safari, AppFixtures.notes(7, "Groceries")]

    @Test("a window id of a window that isn't on screen is windowAway")
    func windowAway() {
        let docked = [AppFixtures.notes(7, "Groceries", at: .dock)]

        #expect(
            TargetResolver.resolve(.windowID(7), in: docked) == .failure(.windowAway(7)))
    }

    @Test("an app name finds its first window on screen")
    func firstOnScreen() throws {
        let notes = AppEntry(
            pid: 200, bundleID: "com.apple.Notes", name: "Notes",
            windows: [AppFixtures.window(7, "Docked", at: .dock), AppFixtures.window(8, "Here")])

        #expect(try TargetResolver.resolve(.appName("notes"), in: [notes]).get().window.id == 8)
    }

    @Test("an app whose windows are all off screen is noSuchApp")
    func allOffScreen() {
        let hidden = [AppFixtures.notes(7, "G", at: .hiddenApp)]

        #expect(
            TargetResolver.resolve(.appName("Notes"), in: hidden) == .failure(.noSuchApp("Notes")))
    }

    @Test(
        "a window id, or an app name in any case, finds the window",
        arguments: [ShowTarget.windowID(42), .appName("safari")]
    )
    func found(target: ShowTarget) throws {
        let resolved = try TargetResolver.resolve(target, in: apps).get()

        #expect(resolved.app == AppFixtures.safari)
        #expect(resolved.window == AppFixtures.safari.windows.first)
    }

    @Test("a window id finds a window of a later app")
    func laterApp() throws {
        let resolved = try TargetResolver.resolve(.windowID(7), in: apps).get()

        #expect(resolved.app == AppFixtures.notes(7, "Groceries"))
    }

    @Test("an unknown window id is noSuchWindow")
    func unknownWindow() {
        #expect(TargetResolver.resolve(.windowID(99), in: apps) == .failure(.noSuchWindow(99)))
    }

    @Test("an unknown app name is noSuchApp")
    func unknownApp() {
        #expect(TargetResolver.resolve(.appName("Nope"), in: apps) == .failure(.noSuchApp("Nope")))
    }

    @Test("an app without windows is noSuchApp")
    func appWithoutWindows() {
        let empty = AppFixtures.app("Safari", windows: [])

        #expect(
            TargetResolver.resolve(.appName("Safari"), in: [empty])
                == .failure(.noSuchApp("Safari"))
        )
    }

    @Test("the first app with that name and a window wins, and its first window")
    func firstMatchWins() throws {
        let candidates = [
            AppFixtures.app("Safari", windows: []),
            AppFixtures.app(
                "Safari",
                windows: [AppFixtures.window(50, "First"), AppFixtures.window(51, "Second")]
            ),
            AppFixtures.app("Safari", windows: [AppFixtures.window(60, "Other")]),
        ]

        let resolved = try TargetResolver.resolve(.appName("Safari"), in: candidates).get()

        #expect(resolved.window.id == 50)
    }

    @Test("the title is the app name and the window title")
    func title() throws {
        let resolved = try TargetResolver.resolve(.windowID(42), in: apps).get()

        #expect(resolved.title == "Safari — GitHub")
    }

    @Test(
        "a window whose title is blank once sanitised is titled by the app name alone",
        arguments: ["", "\u{1B}\u{07}", "\t", "   ", "\u{200B}"]
    )
    func untitledWindow(blankTitle: String) throws {
        let untitled = AppFixtures.safari(title: blankTitle)

        let resolved = try TargetResolver.resolve(.windowID(42), in: [untitled]).get()

        #expect(resolved.title == "Safari")
    }

    @Test("the title is left raw; whoever prints it sanitises it")
    func titleUnsanitised() throws {
        let hostile = AppFixtures.safari(title: "a\u{1B}[2Jb")

        let resolved = try TargetResolver.resolve(.windowID(42), in: [hostile]).get()

        #expect(resolved.title == "Safari — a\u{1B}[2Jb")
    }
}
