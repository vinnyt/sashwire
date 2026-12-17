import SashwireCore
import Testing

@testable import SashwireCLI

@Suite("tags for windows that aren't on screen")
struct PlaceTextTests {
    private let dim = PickerText.SGR.dim
    private let reset = PickerText.SGR.reset

    private func page(_ lines: [PickerLine]) -> PickerPage {
        PickerPage(
            title: "T", counts: "", notice: nil, query: "", banner: nil, refusal: nil,
            lines: lines, selected: nil, top: 0, footer: "")
    }

    @Test("each place has its tag")
    func tags() {
        #expect(PlaceText.tag(.dock) == "in Dock")
        #expect(PlaceText.tag(.hiddenApp) == "hidden")
        #expect(PlaceText.tag(.otherSpace) == "other Space")
    }

    @Test("a tag is drawn dim after the title, and the title is cut first so the tag shows whole")
    func tagAfterTitle() {
        let docked = page([
            PickerLine(primary: "Notes", secondary: "Groceries", style: .plain, tag: "in Dock")
        ])

        #expect(
            PickerText.rowTexts(docked, columns: 80, rows: 10)[2]
                == "  Notes  Groceries  " + dim + "in Dock" + reset)

        let narrow = PickerText.rowTexts(docked, columns: 24, rows: 10)[2]
        #expect(narrow.hasSuffix("  " + dim + "in Dock" + reset))
        #expect(narrow.hasPrefix("  Notes  Groc"))
        let plain = narrow.replacingOccurrences(of: dim, with: "")
            .replacingOccurrences(of: reset, with: "")
        #expect(CellWidth.of(plain) == 24)
    }

    @Test("a tagged row whose title was cut to blank draws its tag where titles start")
    func blankTitle() {
        let notes = PickerLine(primary: "Notes", secondary: "", style: .plain, tag: "in Dock")
        let alone = page([notes])
        #expect(
            PickerText.rowTexts(alone, columns: 80, rows: 10)[2]
                == "  Notes  " + dim + "in Dock" + reset)

        let safari = PickerLine(primary: "Safari", secondary: "GitHub", style: .plain)
        let after = page([safari, notes])
        #expect(
            PickerText.rowTexts(after, columns: 80, rows: 10)[3]
                == "  Notes   " + dim + "in Dock" + reset)
    }

    @Test("a tag's layout leaves the tag whole")
    func layout() {
        #expect(
            PlaceText.layout(tag: "", titled: true, free: 30)
                == PlaceText.TagLayout(titleCells: 30, gapCells: 0))
        #expect(
            PlaceText.layout(tag: "in Dock", titled: true, free: 30)
                == PlaceText.TagLayout(titleCells: 21, gapCells: 2))
        #expect(
            PlaceText.layout(tag: "in Dock", titled: true, free: 5)
                == PlaceText.TagLayout(titleCells: 0, gapCells: 2))
        #expect(
            PlaceText.layout(tag: "in Dock", titled: false, free: 30)
                == PlaceText.TagLayout(titleCells: 0, gapCells: 0))
    }

    @Test("the picker tags a window that isn't on screen")
    func pickerTags() {
        var picker = WindowPicker()
        picker.listed([AppFixtures.notes(7, "Groceries", at: .hiddenApp)])
        #expect(picker.page(terminalRows: 24).lines.first?.tag == "hidden")

        picker.listed([AppFixtures.notes(7, "", at: .dock)])
        #expect(picker.page(terminalRows: 24).lines.first?.tag == "in Dock")
    }
}
