import SashwireCore
import Testing

@testable import SashwireCLI

@Suite("show geometry")
struct ShowGeometryTests {
    // 80 × 24 cells of 10 × 20 pixels. The content is rows 1 to 23, under
    // the title row: 800 × 460 pixels.
    private let terminal = TerminalSize(columns: 80, rows: 24, cellWidth: 10, cellHeight: 20)

    // The one pane of `terminal`.
    private let pane: PaneFrame

    init() throws {
        pane = try .onePane(in: terminal)
    }

    @Test(
        "the cell size is the terminal's pixels over its cells, rounded down",
        arguments: [(800, 480), (805, 487)]
    )
    func cellSize(pixelWidth: Int, pixelHeight: Int) {
        let size = ShowGeometry.cellSize(
            columns: 80, rows: 24, pixelWidth: pixelWidth, pixelHeight: pixelHeight)

        #expect(size == CellSize(width: 10, height: 20))
    }

    @Test("no pixels, or no cells, give no cell size")
    func cellSizeUnknown() {
        #expect(ShowGeometry.cellSize(columns: 80, rows: 24, pixelWidth: 0, pixelHeight: 0) == nil)
        #expect(
            ShowGeometry.cellSize(columns: 0, rows: 24, pixelWidth: 800, pixelHeight: 480) == nil)
    }

    @Test("the pane size is the content's pixels, without the title row")
    func paneSizeExcludesTitleRow() {
        #expect(
            ShowGeometry.paneSize(windowID: 42, in: pane)
                == PaneSize(windowID: 42, pixelWidth: 800, pixelHeight: 460))
    }

    @Test("a wide frame fills the content's width and is centred across it")
    func placementWide() {
        #expect(
            ShowGeometry.placement(frameWidth: 16, frameHeight: 10, in: pane)
                == Placement(column: 3, row: 1, columns: 74, rows: 23))
    }

    @Test("a tall frame fills the content's height and is centred along it")
    func placementTall() {
        #expect(
            ShowGeometry.placement(frameWidth: 500, frameHeight: 1000, in: pane)
                == Placement(column: 28, row: 1, columns: 23, rows: 23))
    }

    @Test("a frame the content's size fills the content")
    func placementExact() {
        #expect(
            ShowGeometry.placement(frameWidth: 800, frameHeight: 460, in: pane)
                == Placement(column: 0, row: 1, columns: 80, rows: 23))
    }

    @Test("a frame thinner than a cell still covers one, centred")
    func placementNeverZero() {
        #expect(
            ShowGeometry.placement(frameWidth: 10_000, frameHeight: 1, in: pane)
                == Placement(column: 0, row: 12, columns: 80, rows: 1))
    }

    @Test("a terminal too small for a usable pane has no pane size or placement")
    func unusableTerminal() throws {
        let small = try PaneFrame.onePane(
            in: TerminalSize(columns: 8, rows: 2, cellWidth: 10, cellHeight: 20))

        #expect(ShowGeometry.paneSize(windowID: 42, in: small) == nil)
        #expect(ShowGeometry.placement(frameWidth: 16, frameHeight: 10, in: small) == nil)
    }

    @Test(
        "a frame without pixels on an axis has no placement",
        arguments: [(0, 10), (16, 0), (-1, 10)]
    )
    func degenerateFrame(width: Int, height: Int) {
        #expect(
            ShowGeometry.placement(frameWidth: width, frameHeight: height, in: pane)
                == nil)
    }

    @Test("a terminal with no cell size has no pane size or placement")
    func zeroCellSize() throws {
        let unsized = try PaneFrame.onePane(
            in: TerminalSize(columns: 80, rows: 24, cellWidth: 0, cellHeight: 0))

        #expect(ShowGeometry.paneSize(windowID: 42, in: unsized) == nil)
        #expect(ShowGeometry.placement(frameWidth: 16, frameHeight: 10, in: unsized) == nil)
    }

    @Test("a pane wider than UInt32 pixels has no pane size")
    func hugePaneHasNoSize() throws {
        let huge = try PaneFrame.onePane(
            in: TerminalSize(columns: 80, rows: 24, cellWidth: Int(UInt32.max), cellHeight: 20))

        #expect(ShowGeometry.paneSize(windowID: 42, in: huge) == nil)
    }

    // No layout makes such a frame, but `PaneFrame` is public: the cell
    // size is the content's pixels over its cells. Content of no cells,
    // and 79 pixels over 80 columns.
    @Test(
        "a pane without a whole pixel for each cell has no placement",
        arguments: [(0, 0, 800, 460), (80, 23, 79, 460)]
    )
    func cellsWithoutPixels(columns: Int, rows: Int, width: Int, height: Int) {
        let pane = PaneFrame(
            id: ShowPane.firstID, title: CellRect(column: 0, row: 0, columns: columns, rows: 1),
            content: CellRect(column: 0, row: 1, columns: columns, rows: rows),
            contentPixels: PixelBox(x: 0, y: 20, width: width, height: height), isUsable: true)

        #expect(ShowGeometry.placement(frameWidth: 16, frameHeight: 10, in: pane) == nil)
    }

    @Test("a pane beside another sizes the window to its own content")
    func paneBeside() {
        #expect(
            ShowGeometry.paneSize(windowID: 42, in: PaneFixtures.right)
                == PaneSize(windowID: 42, pixelWidth: 400, pixelHeight: 460))
    }

    @Test("a frame is letterboxed in its own pane's content")
    func placementBeside() {
        #expect(
            ShowGeometry.placement(frameWidth: 16, frameHeight: 10, in: PaneFixtures.right)
                == Placement(column: 40, row: 6, columns: 40, rows: 13))
    }
}

extension PaneFrame {
    // The frame of a session's one pane in `terminal`, which it fills.
    static func onePane(in terminal: TerminalSize) throws -> PaneFrame {
        try #require(PaneLayout(pane: ShowPane.firstID).frames(in: terminal).first)
    }
}
