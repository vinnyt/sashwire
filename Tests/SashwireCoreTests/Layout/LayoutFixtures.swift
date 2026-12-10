import Testing

@testable import SashwireCore

/// The terminal most layout tests use: 80 x 24 cells of 10 x 20 pixels.
let standardTerminal = TerminalSize(columns: 80, rows: 24, cellWidth: 10, cellHeight: 20)

/// Panes 1 | 3 | 2 on the standard terminal: split right from 1 to make 2,
/// then from 1 again to make 3, which ends up between them. Pane 3 has
/// focus.
func threeAcross() -> PaneLayout {
    var layout = PaneLayout(pane: PaneID(1))
    #expect(layout.split(.right, newPane: PaneID(2), in: standardTerminal) == .split)
    #expect(layout.focus(PaneID(1)) == true)
    #expect(layout.split(.right, newPane: PaneID(3), in: standardTerminal) == .split)
    return layout
}

/// A 2 x 2 grid on the standard terminal, panes 1 2 on top and 3 4 below,
/// built from splits. Pane 3 has focus.
func twoByTwo() -> PaneLayout {
    var layout = PaneLayout(pane: PaneID(1))
    #expect(layout.split(.right, newPane: PaneID(2), in: standardTerminal) == .split)
    #expect(layout.split(.below, newPane: PaneID(4), in: standardTerminal) == .split)
    #expect(layout.focus(PaneID(1)) == true)
    #expect(layout.split(.below, newPane: PaneID(3), in: standardTerminal) == .split)
    return layout
}

/// Whether the layout's title, content and divider rectangles cover each
/// cell of `size` exactly once, with no gap, no overlap and nothing outside.
func coversEveryCellOnce(_ layout: PaneLayout, in size: TerminalSize) -> Bool {
    let frames = layout.frames(in: size)
    let rects = frames.flatMap { [$0.title, $0.content] } + layout.dividers(in: size)
    var hits = [[Int]](repeating: [Int](repeating: 0, count: size.columns), count: size.rows)

    for rect in rects {
        guard rect.columns >= 0, rect.rows >= 0 else {
            return false
        }
        for row in rect.row..<(rect.row + rect.rows) {
            for column in rect.column..<(rect.column + rect.columns) {
                guard hits.indices.contains(row), hits[row].indices.contains(column) else {
                    return false
                }
                hits[row][column] += 1
            }
        }
    }

    return hits.allSatisfy { $0.allSatisfy { $0 == 1 } }
}
