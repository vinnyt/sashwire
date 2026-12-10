import Foundation

/// A row a picker lists. Its key says which row it is across refreshes and
/// filter edits, so the selection can stay on it.
protocol PickRow: Sendable {
    /// What identifies the row, such as a window id.
    associatedtype Key: Hashable & Sendable

    /// The row's identity.
    var key: Key { get }

    /// Whether the row is kept by the filter `query`.
    func matches(_ query: String) -> Bool
}

/// The picker's filter: plain substring matching, without fuzziness.
enum PickerFilter {
    private static let folding: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]

    /// Whether `query` appears in any of `fields`, ignoring case and
    /// diacritics ("cafe" finds "Le Café"). An empty query matches.
    static func matches(_ query: String, in fields: [String]) -> Bool {
        if query.isEmpty {
            return true
        }

        return fields.contains { $0.range(of: query, options: folding) != nil }
    }
}

/// A picker's list: the items the filter keeps, in order, then an optional
/// pinned row that every filter keeps; the selected row; and the first row
/// in view. No terminal, no I/O.
struct PickList<Row: PickRow>: Sendable {
    /// The filter text typed so far.
    private(set) var query = ""

    /// The matching items in order, then the pinned row.
    private(set) var rows: [Row] = []

    /// How many items match the filter, not counting the pinned row.
    private(set) var matchCount = 0

    /// The selected row's index in `rows`; 0 when there are no rows.
    private(set) var selectedIndex = 0

    /// The index in `rows` of the first row in view.
    private(set) var top = 0

    private let pinned: Row?
    private var items: [Row] = []

    /// An empty list, with `pinned` as its last row when given.
    init(pinned: Row? = nil) {
        self.pinned = pinned
        refilter()
    }

    /// The selected row, or nil when there are no rows.
    var selected: Row? {
        rows.indices.contains(selectedIndex) ? rows[selectedIndex] : nil
    }

    /// Replaces the items, for example with a refreshed window list.
    mutating func setItems(_ items: [Row]) {
        self.items = items
        refilter()
    }

    /// Adds `text` to the end of the filter.
    mutating func type(_ text: String) {
        query += text
        refilter()
    }

    /// Deletes the filter's last character, if any.
    mutating func deleteBackward() {
        if query.isEmpty {
            return
        }

        query.removeLast()
        refilter()
    }

    /// Empties the filter.
    mutating func clearQuery() {
        query = ""
        refilter()
    }

    /// Moves the selection `offset` rows down (up when negative), stopping
    /// at the first and last rows.
    mutating func move(by offset: Int) {
        // Compared as distances, so `.max` and `.min` can't overflow.
        let last = lastIndex
        if offset >= last - selectedIndex {
            selectedIndex = last
        } else if offset <= -selectedIndex {
            selectedIndex = 0
        } else {
            selectedIndex += offset
        }
    }

    /// Selects the first row.
    mutating func moveToFirst() {
        selectedIndex = 0
    }

    /// Selects the last row.
    mutating func moveToLast() {
        selectedIndex = lastIndex
    }

    /// Selects the row at `index`; an index outside the rows is ignored.
    mutating func select(_ index: Int) {
        guard rows.indices.contains(index) else {
            return
        }

        selectedIndex = index
    }

    /// Moves `top` the least needed for `visible` rows from it to hold the
    /// selection, without leaving room below the last row. With no room at
    /// all the selected row alone counts as in view.
    mutating func scroll(toShow visible: Int) {
        let height = max(visible, 1)
        top = min(top, max(rows.count - height, 0))

        if selectedIndex < top {
            top = selectedIndex
        } else if selectedIndex - top >= height {
            top = selectedIndex - height + 1
        }
    }

    private var lastIndex: Int {
        max(rows.count - 1, 0)
    }

    // Rebuilds the rows after the items or the filter change. The
    // selection follows its row's key, else goes to the first row. When
    // no item was listed, the pinned row was selected only for being the
    // last row left, so its key isn't kept.
    private mutating func refilter() {
        let selectedKey = matchCount > 0 ? selected?.key : nil
        let matching = items.filter { $0.matches(query) }

        matchCount = matching.count
        rows = matching
        if let pinned {
            rows.append(pinned)
        }

        selectedIndex = rows.firstIndex { $0.key == selectedKey } ?? 0
        top = min(top, lastIndex)
    }
}
