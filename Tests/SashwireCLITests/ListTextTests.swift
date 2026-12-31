import SashwireCore
import Testing

@testable import SashwireCLI

@Suite("sashwire list output")
struct ListTextTests {
    @Test("each window is one line: id, app name and title, separated by tabs")
    func rows() {
        let text = ListText.render([AppFixtures.safari, AppFixtures.notes(7, "Groceries")])

        #expect(text == "42\tSafari\tGitHub\n7\tNotes\tGroceries\n")
    }

    @Test("a window that isn't on screen gets its tag as a fourth field")
    func tagField() {
        #expect(
            ListText.render([AppFixtures.notes(7, "Groceries", at: .dock)])
                == "7\tNotes\tGroceries\tin Dock\n")
        #expect(ListText.render([AppFixtures.safari]) == "42\tSafari\tGitHub\n")
    }

    // Review Focus 6.
    @Test("a tagged line stays one line of four fields whatever its title holds")
    func taggedLineStaysOneLine() {
        let title = "a\tb\nc\r"
        let text = ListText.render([AppFixtures.notes(7, title, at: .otherSpace)])

        #expect(text.split(separator: "\n").count == 1)
        #expect(text.hasSuffix("\tother Space\n"))
        #expect(text.split(separator: "\t").count == 4)
    }

    @Test("no apps print nothing")
    func noApps() {
        #expect(ListText.render([]).isEmpty)
    }

    @Test("every window of an app is listed, in order")
    func severalWindows() {
        let app = AppFixtures.app(
            "Notes",
            windows: [AppFixtures.window(7, "Groceries"), AppFixtures.window(8, "Ideas")]
        )

        #expect(ListText.render([app]) == "7\tNotes\tGroceries\n8\tNotes\tIdeas\n")
    }

    @Test(
        "a title that is blank once sanitised is listed as (untitled)",
        arguments: ["", "\u{1B}\u{07}", "\t", "   ", "\u{200B}"]
    )
    func untitled(title: String) {
        let text = ListText.render([AppFixtures.safari(title: title)])

        #expect(text == "42\tSafari\t(untitled)\n")
    }

    @Test(
        "titles are made inert and cut to 80 cells",
        arguments: [
            ("\u{1B}[2J\tx", "42\tSafari\t[2J x\n"),
            (
                String(repeating: "t", count: 100),
                "42\tSafari\t" + String(repeating: "t", count: 79) + "…\n"
            ),
        ]
    )
    func hostileTitles(title: String, expected: String) {
        #expect(ListText.render([AppFixtures.safari(title: title)]) == expected)
    }

    @Test(
        "app names are made inert and cut to 40 cells",
        arguments: [
            ("Evil\tApp\u{1B}[2J", "Evil App[2J"),
            (String(repeating: "a", count: 50), String(repeating: "a", count: 39) + "…"),
        ]
    )
    func hostileAppNames(name: String, expected: String) {
        let app = AppFixtures.app(name, windows: [AppFixtures.window(5, "Doc")])

        #expect(ListText.render([app]) == "5\t\(expected)\tDoc\n")
    }
}
