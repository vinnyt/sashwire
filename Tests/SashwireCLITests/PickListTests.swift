import Testing

@testable import SashwireCLI

// A row for list tests: a key and a name the filter looks at.
private struct NameRow: PickRow, Equatable {
    let key: Int
    let name: String

    func matches(_ query: String) -> Bool {
        PickerFilter.matches(query, in: [name])
    }
}

@Suite("picker list")
struct PickListTests {
    // Five rows, keys 0 to 4.
    private static let greek = ["Alpha", "Beta", "Gamma", "Delta", "Epsilon"]
        .enumerated()
        .map { NameRow(key: $0.offset, name: $0.element) }

    private static let launch = NameRow(key: 99, name: "Launch…")

    // `count` rows, keys 0 to `count - 1`.
    private static func numbered(_ count: Int) -> [NameRow] {
        (0..<count).map { NameRow(key: $0, name: "Row \($0)") }
    }

    private static func greekList() -> PickList<NameRow> {
        var list = PickList<NameRow>()
        list.setItems(greek)
        return list
    }

    @Test("the filter ignores case and diacritics")
    func filterFolds() {
        #expect(PickerFilter.matches("cafe", in: ["Le Café"]))
        #expect(PickerFilter.matches("CAFÉ", in: ["Notes", "le cafe"]))
        #expect(PickerFilter.matches("", in: []))
        #expect(!PickerFilter.matches("tea", in: ["Le Café"]))
    }

    @Test("typing, deleting and clearing edit the filter")
    func queryEditing() {
        var list = Self.greekList()

        list.type("e")
        list.type("l")
        #expect(list.query == "el")
        #expect(list.rows.map(\.name) == ["Delta"])
        #expect(list.matchCount == 1)

        list.deleteBackward()
        #expect(list.rows.map(\.name) == ["Beta", "Delta", "Epsilon"])

        list.clearQuery()
        list.deleteBackward()
        #expect(list.query.isEmpty)
        #expect(list.rows == Self.greek)

        list.type("é")
        list.deleteBackward()
        #expect(list.query.isEmpty)
    }

    @Test("the selection stays on the same window across a refresh")
    func keepsSelection() {
        var list = Self.greekList()
        list.select(3)

        list.setItems(Self.greek.reversed())
        #expect(list.selected?.name == "Delta")
        #expect(list.selectedIndex == 1)

        list.setItems(Self.greek)
        list.type("ta")
        #expect(list.selected?.name == "Delta")
        #expect(list.selectedIndex == 1)
    }

    @Test("the selection goes to the first row when its row is gone")
    func selectionReset() {
        var list = Self.greekList()
        list.select(3)

        list.setItems(Self.greek.filter { $0.name != "Delta" })
        #expect(list.selectedIndex == 0)
        #expect(list.selected?.name == "Alpha")

        list.select(2)
        list.type("ta")
        #expect(list.selectedIndex == 0)
        #expect(list.selected?.name == "Beta")
    }

    @Test("the pinned row is always last and never filtered")
    func pinned() {
        var list = PickList(pinned: Self.launch)
        #expect(list.rows == [Self.launch])

        list.setItems(Self.greek)
        #expect(list.rows == Self.greek + [Self.launch])
        #expect(list.matchCount == Self.greek.count)

        list.type("zzz")
        #expect(list.rows == [Self.launch])
        #expect(list.matchCount == 0)
        #expect(list.selected == Self.launch)

        // Launch… was selected only because it was the only row left.
        list.clearQuery()
        #expect(list.selectedIndex == 0)
        #expect(list.selected?.name == "Alpha")
    }

    @Test("a pinned list starts on the first row, not the pinned one")
    func pinnedStartsOnFirstRow() {
        var list = PickList(pinned: Self.launch)

        list.setItems(Self.greek)

        #expect(list.selectedIndex == 0)
        #expect(list.selected?.name == "Alpha")
    }

    @Test("the pinned row chosen while items are listed stays selected")
    func pinnedChosenStays() {
        var list = PickList(pinned: Self.launch)
        list.setItems(Self.greek)
        list.moveToLast()

        list.setItems(Self.greek.reversed())
        #expect(list.selected == Self.launch)
        #expect(list.selectedIndex == Self.greek.count)

        list.type("ta")
        #expect(list.selected == Self.launch)
        #expect(list.selectedIndex == 2)
    }

    @Test("moving clamps at both ends")
    func clampedMoves() {
        var list = Self.greekList()

        list.move(by: -1)
        #expect(list.selectedIndex == 0)
        list.move(by: 2)
        #expect(list.selectedIndex == 2)
        list.move(by: 10)
        #expect(list.selectedIndex == 4)
        list.move(by: .max)
        #expect(list.selectedIndex == 4)
        list.move(by: .min)
        #expect(list.selectedIndex == 0)

        list.moveToLast()
        #expect(list.selectedIndex == 4)
        list.moveToFirst()
        #expect(list.selectedIndex == 0)
    }

    @Test("selecting outside the rows is ignored")
    func selectOutOfRange() {
        var list = Self.greekList()
        list.select(4)

        list.select(5)
        list.select(-1)

        #expect(list.selectedIndex == 4)
    }

    @Test("scrolling keeps the selection in view")
    func scrollFollows() {
        var list = PickList<NameRow>()
        list.setItems(Self.numbered(30))

        list.scroll(toShow: 10)
        #expect(list.top == 0)

        list.move(by: 12)
        list.scroll(toShow: 10)
        #expect(list.top == 3)

        list.move(by: -5)
        list.scroll(toShow: 10)
        #expect(list.top == 3)

        list.move(by: -6)
        list.scroll(toShow: 10)
        #expect(list.top == 1)

        list.moveToLast()
        list.scroll(toShow: 10)
        #expect(list.top == 20)

        // With no room the selected row alone is in view.
        list.scroll(toShow: 0)
        #expect(list.top == 29)
    }

    @Test("shrinking below the scroll position clamps it")
    func shrinkBelowTop() {
        var list = PickList<NameRow>()
        list.setItems(Self.numbered(30))
        list.moveToLast()
        list.scroll(toShow: 10)
        #expect(list.top == 20)

        list.setItems(Self.numbered(5))
        #expect((0...4).contains(list.top))
        #expect(list.rows.indices.contains(list.selectedIndex))

        list.scroll(toShow: 10)
        #expect(list.top == 0)
    }

    @Test("a filter that leaves nothing selects nothing safely")
    func filterLeavesNothing() {
        var list = Self.greekList()
        list.moveToLast()
        list.type("zzz")

        list.move(by: 1)
        list.moveToLast()
        list.select(0)
        list.scroll(toShow: 5)

        #expect(list.rows.isEmpty)
        #expect(list.matchCount == 0)
        #expect(list.selected == nil)
        #expect(list.selectedIndex == 0)
        #expect(list.top == 0)
    }
}
