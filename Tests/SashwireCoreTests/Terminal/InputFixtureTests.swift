import Foundation
import Testing

@testable import SashwireCore

/// A key event.
private func key(
    _ action: KeyAction, _ key: TerminalKey, _ modifiers: KeyModifiers = [], text: String = ""
) -> TerminalInput {
    .key(KeyPress(key: key, modifiers: modifiers, action: action, text: text))
}

/// A mouse report.
private func mouse(_ action: MouseReportAction, _ modifiers: KeyModifiers = [], x: Int, y: Int)
    -> TerminalInput
{
    .mouse(MouseReport(action: action, x: x, y: y, modifiers: modifiers))
}

// Fixture rows hold real terminal captures and protocol examples. Each
// row's bytes, fed to a new parser and flushed, must give the row's
// expected events, written in `InputNotation`.
@Suite("Input fixtures", .timeLimit(.minutes(1)))
struct InputFixtureTests {
    @Test("every fixture file loads, and together they hold rows")
    func fixturesLoad() throws {
        var rows = 0
        for file in InputFixtures.files {
            rows += try InputFixtures.load(file).count
        }
        #expect(rows > 0)
    }

    // A fixture file missing from the list would never be decoded.
    @Test("the fixture directory holds exactly the listed files")
    func fixtureFilesListed() {
        #expect(InputFixtures.bundledFiles() == InputFixtures.files.sorted())
    }

    @Test(
        "a malformed row throws, naming its line",
        arguments: [
            "two fields\t-",
            "bad hex\t\\xZZ\t-",
            "unknown escape\t\\q\t-",
        ]
    )
    func badRowsThrow(row: String) {
        let text = "# source: test\nfine\t\\e[?31u\tkbd-flags 31\n\(row)\n"
        let error = #expect(throws: InputFixtureError.self) {
            try InputFixtures.parse(text, file: "test.tsv")
        }
        #expect(error?.description.hasPrefix("test.tsv:3: ") == true)
    }

    @Test("a file must start with its source")
    func sourceLineRequired() {
        let error = #expect(throws: InputFixtureError.self) {
            try InputFixtures.parse("fine\t\\e[?31u\tkbd-flags 31\n", file: "test.tsv")
        }
        #expect(error?.description.hasPrefix("test.tsv:1: ") == true)
    }

    @Test(
        "the notation names every kind of input",
        arguments: [
            ([], "-"),
            ([key(.tap, .character("A"), text: "A")], #"tap A "A""#),
            ([key(.press, .character(" "), .control)], "press space+ctrl"),
            (
                [key(.release, .named(.pageDown), [.numLock, .shift])],
                "release pageDown+shift+numLock"
            ),
            (
                [key(.press, .named(.enter), [.alt, .superKey, .hyper, .meta, .capsLock])],
                "press enter+alt+super+hyper+meta+capsLock"
            ),
            ([key(.repeated, .function(12))], "repeat F12"),
            ([key(.press, .modifier(.superKey), .superKey)], "press mod:super+super"),
            ([key(.press, .unmapped(57_358))], "press unmapped:57358"),
            ([mouse(.press(.middle), .alt, x: 10, y: 20)], "mouse press middle+alt 10,20"),
            ([mouse(.release(.right), x: 1, y: 2)], "mouse release right 1,2"),
            ([mouse(.motion(.left), x: 3, y: 4)], "mouse drag left 3,4"),
            ([mouse(.motion(nil), .shift, x: 5, y: 6)], "mouse move+shift 5,6"),
            ([mouse(.wheel(.down), .control, x: 7, y: 8)], "mouse wheel down+ctrl 7,8"),
            ([.focus(.gained), .focus(.lost)], "focus in | focus out"),
            (
                [.paste(.started), .paste(.text("a\t")), .paste(.text("b")), .paste(.ended)],
                #"paste start | paste "a\tb" | paste end"#
            ),
            ([.graphicsReply(imageID: 31, message: "OK")], #"graphics 31 "OK""#),
            ([.deviceAttributes, .cellSize(width: 10, height: 20)], "da1 | cell 10x20"),
            ([.keyboardFlags(31)], "kbd-flags 31"),
            ([.modeReport(mode: 1016, setting: .permanentlyReset)], "mode 1016 permanentlyReset"),
        ] as [([TerminalInput], String)]
    )
    func notation(inputs: [TerminalInput], expected: String) {
        #expect(InputNotation.describe(inputs) == expected)
    }

    @Test("each fixture row decodes to its expected events", arguments: InputFixtures.all())
    func decodes(_ fixture: InputFixture) {
        var parser = TerminalInputParser()
        let output = parser.feed(fixture.bytes) + parser.flush()
        #expect(InputNotation.describe(output) == fixture.expected)
    }
}
