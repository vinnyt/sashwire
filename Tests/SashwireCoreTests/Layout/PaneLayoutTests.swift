import Testing

@testable import SashwireCore

/// A rectangle of no cells at the origin.
private let noCells = CellRect(column: 0, row: 0, columns: 0, rows: 0)

@Suite("Pane layout")
struct PaneLayoutTests {
    @Test("one pane fills the terminal under a title row")
    func singlePane() {
        let frames = PaneLayout(pane: PaneID(1)).frames(in: standardTerminal)

        #expect(
            frames == [
                PaneFrame(
                    id: PaneID(1),
                    title: CellRect(column: 0, row: 0, columns: 80, rows: 1),
                    content: CellRect(column: 0, row: 1, columns: 80, rows: 23),
                    contentPixels: PixelBox(x: 0, y: 20, width: 800, height: 460),
                    isUsable: true
                )
            ]
        )
    }

    @Test("splitting right puts the new, focused pane beside the old one past a divider")
    func splitRight() {
        var layout = PaneLayout(pane: PaneID(1))

        #expect(layout.split(.right, newPane: PaneID(2), in: standardTerminal) == .split)
        #expect(
            layout.frames(in: standardTerminal) == [
                PaneFrame(
                    id: PaneID(1),
                    title: CellRect(column: 0, row: 0, columns: 39, rows: 1),
                    content: CellRect(column: 0, row: 1, columns: 39, rows: 23),
                    contentPixels: PixelBox(x: 0, y: 20, width: 390, height: 460),
                    isUsable: true
                ),
                PaneFrame(
                    id: PaneID(2),
                    title: CellRect(column: 40, row: 0, columns: 40, rows: 1),
                    content: CellRect(column: 40, row: 1, columns: 40, rows: 23),
                    contentPixels: PixelBox(x: 400, y: 20, width: 400, height: 460),
                    isUsable: true
                ),
            ]
        )
        #expect(
            layout.dividers(in: standardTerminal) == [
                CellRect(column: 39, row: 0, columns: 1, rows: 24)
            ])
        #expect(layout.focused == PaneID(2))
    }

    @Test("splitting below stacks the new pane under the old one with no divider")
    func splitBelow() {
        var layout = PaneLayout(pane: PaneID(1))

        #expect(layout.split(.below, newPane: PaneID(2), in: standardTerminal) == .split)
        #expect(
            layout.frames(in: standardTerminal) == [
                PaneFrame(
                    id: PaneID(1),
                    title: CellRect(column: 0, row: 0, columns: 80, rows: 1),
                    content: CellRect(column: 0, row: 1, columns: 80, rows: 11),
                    contentPixels: PixelBox(x: 0, y: 20, width: 800, height: 220),
                    isUsable: true
                ),
                PaneFrame(
                    id: PaneID(2),
                    title: CellRect(column: 0, row: 12, columns: 80, rows: 1),
                    content: CellRect(column: 0, row: 13, columns: 80, rows: 11),
                    contentPixels: PixelBox(x: 0, y: 260, width: 800, height: 220),
                    isUsable: true
                ),
            ]
        )
        #expect(layout.dividers(in: standardTerminal).isEmpty)
        #expect(layout.focused == PaneID(2))
    }

    @Test(
        "titles, contents and dividers tile the terminal exactly through splits and closes",
        arguments: [(80, 24, 6), (81, 25, 6), (23, 11, 4)]
    )
    func tilesExactly(columns: Int, rows: Int, panesAfterSplits: Int) {
        let size = TerminalSize(columns: columns, rows: rows, cellWidth: 10, cellHeight: 20)
        var layout = PaneLayout(pane: PaneID(1))

        // Alternate the axis on each split; refused splits are skipped.
        for id in UInt32(2)...9 {
            let axis: SplitAxis = id.isMultiple(of: 2) ? .right : .below
            _ = layout.split(axis, newPane: PaneID(id), in: size)
            #expect(coversEveryCellOnce(layout, in: size))
        }
        #expect(layout.panes.count == panesAfterSplits)

        // Close panes one by one, moving focus first so closes hit
        // different places in the tree.
        layout.focusNext()
        while case .closed = layout.closeFocused() {
            #expect(coversEveryCellOnce(layout, in: size))
            layout.focusNext()
        }
        #expect(layout.panes.count == 1)
    }

    @Test(
        "a split that would leave a pane under the minimum size is refused",
        arguments: zip(
            [SplitAxis.right, .below],
            [
                TerminalSize(columns: 20, rows: 24, cellWidth: 10, cellHeight: 20),
                TerminalSize(columns: 80, rows: 5, cellWidth: 10, cellHeight: 20),
            ]
        )
    )
    func splitTooSmall(axis: SplitAxis, size: TerminalSize) {
        var layout = PaneLayout(pane: PaneID(1))
        let before = layout

        #expect(layout.split(axis, newPane: PaneID(2), in: size) == .tooSmall)
        #expect(layout == before)
    }

    @Test(
        "a split that leaves both panes exactly at the minimum size is allowed",
        arguments: zip(
            [SplitAxis.right, .below],
            [
                TerminalSize(columns: 21, rows: 24, cellWidth: 10, cellHeight: 20),
                TerminalSize(columns: 80, rows: 6, cellWidth: 10, cellHeight: 20),
            ]
        )
    )
    func splitAtMinimum(axis: SplitAxis, size: TerminalSize) {
        var layout = PaneLayout(pane: PaneID(1))

        #expect(layout.split(axis, newPane: PaneID(2), in: size) == .split)
        #expect(layout.frames(in: size).allSatisfy { $0.isUsable })
    }

    @Test("a split with an id already in the layout is refused")
    func duplicateIDRefused() {
        var layout = PaneLayout(pane: PaneID(1))
        #expect(layout.split(.right, newPane: PaneID(2), in: standardTerminal) == .split)
        let before = layout

        #expect(layout.split(.below, newPane: PaneID(1), in: standardTerminal) == .duplicateID)
        #expect(layout == before)
    }

    @Test("closing the only pane reports the last pane and changes nothing")
    func closeLastPane() {
        var layout = PaneLayout(pane: PaneID(1))
        let before = layout

        #expect(layout.closeFocused() == .lastPane)
        #expect(layout == before)
    }

    @Test("closing a pane gives its space to its sibling, which takes focus")
    func closeMiddlePane() {
        var layout = threeAcross()
        #expect(layout.panes == [PaneID(1), PaneID(3), PaneID(2)])
        #expect(layout.focus(PaneID(3)) == true)

        #expect(layout.closeFocused() == .closed(focus: PaneID(1)))
        #expect(layout.focused == PaneID(1))
        #expect(layout.panes == [PaneID(1), PaneID(2)])
        #expect(
            layout.frames(in: standardTerminal).map(\.content) == [
                CellRect(column: 0, row: 1, columns: 39, rows: 23),
                CellRect(column: 40, row: 1, columns: 40, rows: 23),
            ]
        )
        #expect(coversEveryCellOnce(layout, in: standardTerminal))
    }

    @Test("closing a pane focuses the first pane of its sibling subtree")
    func closeFocusesSiblingSubtree() {
        // 1 | (2 over (3 | 4)): closing 2 leaves 3 | 4 in its place.
        var layout = PaneLayout(pane: PaneID(1))
        #expect(layout.split(.right, newPane: PaneID(2), in: standardTerminal) == .split)
        #expect(layout.split(.below, newPane: PaneID(3), in: standardTerminal) == .split)
        #expect(layout.split(.right, newPane: PaneID(4), in: standardTerminal) == .split)
        #expect(layout.focus(PaneID(2)) == true)

        #expect(layout.closeFocused() == .closed(focus: PaneID(3)))
        #expect(layout.panes == [PaneID(1), PaneID(3), PaneID(4)])
    }

    @Test("a terminal shrunk below the minimum keeps its panes but marks them unusable")
    func shrinkMarksUnusable() {
        var layout = PaneLayout(pane: PaneID(1))
        #expect(layout.split(.right, newPane: PaneID(2), in: standardTerminal) == .split)
        let small = TerminalSize(columns: 15, rows: 24, cellWidth: 10, cellHeight: 20)

        let frames = layout.frames(in: small)
        let rects = frames.flatMap { [$0.title, $0.content] } + layout.dividers(in: small)

        #expect(frames.map(\.id) == [PaneID(1), PaneID(2)])
        #expect(frames.allSatisfy { !$0.isUsable })
        #expect(rects.allSatisfy { $0.columns >= 0 && $0.rows >= 0 })
        #expect(frames.allSatisfy { $0.contentPixels.width >= 0 && $0.contentPixels.height >= 0 })
    }

    @Test("only the panes shrunk below the minimum are marked unusable")
    func shrinkMarksOnlySmallPanes() {
        // 1 | (2 over 3) on 80 x 5: pane 1 is 39 x 5, pane 2 is 40 x 2 (under
        // the 3-row minimum) and pane 3 is 40 x 3.
        var layout = PaneLayout(pane: PaneID(1))
        #expect(layout.split(.right, newPane: PaneID(2), in: standardTerminal) == .split)
        #expect(layout.split(.below, newPane: PaneID(3), in: standardTerminal) == .split)
        let short = TerminalSize(columns: 80, rows: 5, cellWidth: 10, cellHeight: 20)

        let frames = layout.frames(in: short)

        #expect(frames.map(\.id) == [PaneID(1), PaneID(2), PaneID(3)])
        #expect(frames.map(\.isUsable) == [true, false, true])
    }

    @Test("a cell size of zero gives empty pixel boxes and the same cells")
    func zeroCellSize() {
        var layout = PaneLayout(pane: PaneID(1))
        #expect(layout.split(.right, newPane: PaneID(2), in: standardTerminal) == .split)
        let zeroCells = TerminalSize(columns: 80, rows: 24, cellWidth: 0, cellHeight: 0)

        let frames = layout.frames(in: zeroCells)
        let expected = layout.frames(in: standardTerminal)

        #expect(frames.map(\.title) == expected.map(\.title))
        #expect(frames.map(\.content) == expected.map(\.content))
        #expect(frames.allSatisfy { $0.contentPixels == PixelBox(x: 0, y: 0, width: 0, height: 0) })
    }

    @Test("an empty terminal still has every pane, all empty and unusable")
    func emptyTerminal() {
        var layout = PaneLayout(pane: PaneID(1))
        #expect(layout.split(.right, newPane: PaneID(2), in: standardTerminal) == .split)
        let empty = TerminalSize(columns: 0, rows: 0, cellWidth: 10, cellHeight: 20)

        let frames = layout.frames(in: empty)

        #expect(frames.map(\.id) == [PaneID(1), PaneID(2)])
        #expect(frames.allSatisfy { $0.title == noCells && $0.content == noCells })
        #expect(frames.allSatisfy { $0.contentPixels == PixelBox(x: 0, y: 0, width: 0, height: 0) })
        #expect(frames.allSatisfy { !$0.isUsable })
        #expect(layout.dividers(in: empty).allSatisfy { $0 == noCells })
    }

    @Test(
        "negative terminal and cell sizes count as zero",
        arguments: zip(
            [
                TerminalSize(columns: -80, rows: -24, cellWidth: 10, cellHeight: 20),
                TerminalSize(columns: 80, rows: 24, cellWidth: -10, cellHeight: -20),
            ],
            [
                TerminalSize(columns: 0, rows: 0, cellWidth: 10, cellHeight: 20),
                TerminalSize(columns: 80, rows: 24, cellWidth: 0, cellHeight: 0),
            ]
        )
    )
    func negativeSizes(size: TerminalSize, clamped: TerminalSize) {
        var layout = PaneLayout(pane: PaneID(1))
        #expect(layout.split(.right, newPane: PaneID(2), in: standardTerminal) == .split)

        #expect(layout.frames(in: size) == layout.frames(in: clamped))
        #expect(layout.dividers(in: size) == layout.dividers(in: clamped))
    }
}
