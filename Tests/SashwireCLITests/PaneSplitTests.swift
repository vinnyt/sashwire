import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias Launch = LaunchListFlowTests
private typealias Loop = ShowFlowLoopTests

// Splitting and closing panes by keys, with splits on, in a Kitty
// terminal of `PickerRig.fullTerminal` unless a test says: one pane shows
// window 42 with frame 1 drawn whole, in the state and in the terminal.
// After every split and close the layout's panes are the set's, and its
// focus the pane acted on (`agrees(_:)`). Driven a step at a time; the
// closes are in PaneSplitTests+Close.
@Suite("Pane split and close", .timeLimit(.minutes(1)))
struct PaneSplitTests {
    static let one = ShowPane.firstID
    static let two = PaneID(2)

    // Kitty keys. The prefix, as ghostty-1.4.0-macos-kitty.tsv "prefix
    // ctrl+], then tab, q and space" reports Ctrl-] going down; then | as
    // Shift-\, its shifted key and text given as that file's "shift+a,
    // alternate key A" gives them; - and x as "a with its text" reports a.
    static let prefix = "\u{1B}[93;5u"
    static let splitRight = prefix + "\u{1B}[92:124;2;124u"
    static let splitBelow = prefix + "\u{1B}[45;;45u"
    static let close = prefix + "\u{1B}[120;;120u"

    // a going down, its repeat, and its release (kitty-keyboard-spec.tsv
    // "a repeats"); a, b and c each down then up.
    static let aDown = "\u{1B}[97;;97u"
    static let aRepeat = "\u{1B}[97;1:2u"
    static let aUp = "\u{1B}[97;1:3u"
    static let abc =
        aDown + aUp + "\u{1B}[98;;98u\u{1B}[98;1:3u\u{1B}[99;;99u\u{1B}[99;1:3u"

    // 24 rows by 19 columns: split right, each half would have 9 columns,
    // one too few for a pane (`PaneLimits`).
    static let narrow = TerminalSize(columns: 19, rows: 24, cellWidth: 10, cellHeight: 20)

    // Window 42 in the left half of `PickerRig.fullTerminal`, 39 columns
    // by 23 rows, and in the top half, 80 columns by 11 rows.
    static let leftPane = PaneSize(windowID: 42, pixelWidth: 390, pixelHeight: 460)
    static let topPane = PaneSize(windowID: 42, pixelWidth: 800, pixelHeight: 220)

    // The halves of `PickerRig.fullTerminal` split below: rows 0 to 11,
    // and 12 to 23.
    static let top = CellRect(column: 0, row: 0, columns: 80, rows: 12)
    static let bottom = CellRect(column: 0, row: 12, columns: 80, rows: 12)

    // Every image deleted and the screen cleared, in one write.
    static let wiped = Data((FrameDrawing.deleteImages + TerminalControl.clearScreen).utf8)

    @Test("prefix | splits right: the new pane takes focus and opens with the picker")
    func splitsRight() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(over: fake, in: terminal)
        var state = try await Self.oneWindow(flow, start)
        let before = terminal.written.count

        try await flow.read(Data(Self.splitRight.utf8), &state)
        await flow.output.idle()

        let writes = Array(terminal.written.dropFirst(before))
        let size = PickerRig.fullTerminal
        let left = PaneRepliesTests.left
        #expect(state.layout.panes == [Self.one, Self.two])
        #expect(state.layout.focused == Self.two)
        #expect(Self.agrees(state))
        #expect(writes == (try Self.redrawn(state, in: size)))
        #expect(Self.deletesAll(writes) == 1)
        #expect(Self.each(writes.dropFirst(), in: [left, left, PaneRepliesTests.right], size))
        #expect(await Launch.sent(fake, state) == [.resize(Self.leftPane), .listRequest(1)])
        #expect(try Self.placedLive(state, terminal))
        PaneTicksTests.stopTicks(flow, &state)
    }

    @Test("prefix - splits below")
    func splitsBelow() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(over: fake, in: terminal)
        var state = try await Self.oneWindow(flow, start)
        let before = terminal.written.count

        try await flow.read(Data(Self.splitBelow.utf8), &state)
        await flow.output.idle()

        let writes = Array(terminal.written.dropFirst(before))
        let size = PickerRig.fullTerminal
        let rows = state.layout.frames(in: size).map(\.title.row)
        #expect(state.layout.panes == [Self.one, Self.two])
        #expect(state.layout.focused == Self.two)
        #expect(Self.agrees(state))
        #expect(rows == [Self.top.row, Self.bottom.row])
        #expect(writes == (try Self.redrawn(state, in: size)))
        #expect(Self.each(writes.dropFirst(), in: [Self.top, Self.top, Self.bottom], size))
        #expect(await Launch.sent(fake, state) == [.resize(Self.topPane), .listRequest(1)])
        PaneTicksTests.stopTicks(flow, &state)
    }

    @Test("the new picker shows the latest list at once")
    func newPickerListsLatest() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = try await Self.oneWindow(flow, start)
        let apps = [AppFixtures.safari, AppFixtures.notes(7, "Groceries")]
        state.latestList = apps

        try await flow.read(Data(Self.splitRight.utf8), &state)

        let size = PickerRig.fullTerminal
        let right = try #require(state.layout.frames(in: size).first { $0.id == Self.two })
        let canvas = PaneCanvas(right, in: size)
        var listing = PickerRig.listing(apps)
        let page = PaneTitle.pickerScreen(
            listing.page(terminalRows: canvas.rows), on: canvas, mark: .focused)
        #expect(state.panes.pane(Self.two)?.picker.list.rows == listing.list.rows)
        #expect(terminal.written.last == Data(page.utf8))
        PaneTicksTests.stopTicks(flow, &state)
    }

    @Test("a split leaving a half under 10 × 3 changes nothing and the title row says so")
    func noRoomOverWindow() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(over: fake, in: terminal)
        var state = try await Self.oneWindow(flow, start, in: Self.narrow)
        flow.startTicker(every: ShownWindow.hintInterval, &state)
        let layout = state.layout
        let before = terminal.written.count

        try await flow.read(Data(Self.splitRight.utf8), &state)
        let refused = Array(terminal.written.dropFirst(before))
        // The hint's ticks: by the second, its interval has passed once.
        try await flow.tick(state.tickToken, &state)
        let firstTick = terminal.written.count
        try await flow.tick(state.tickToken, &state)

        let note = TerminalControl.titleRow(PaneText.noRoom, columns: Self.narrow.columns)
        let title = TerminalControl.titleRow(ShowRig.title, columns: Self.narrow.columns)
        #expect(state.layout == layout)
        #expect(Self.agrees(state))
        #expect(refused == [Data(note.utf8)])
        #expect(firstTick == before + 1)
        #expect(Array(terminal.written.dropFirst(firstTick)) == [Data(title.utf8)])
        #expect(state.shown?.note == nil)
        #expect(Loop.Resize.resizes(await Launch.sent(fake, state)).isEmpty)
        PaneTicksTests.stopTicks(flow, &state)
    }

    @Test("in a picker, no room to split is a notice until the next key")
    func noRoomInPicker() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = Self.kitty(start, in: Self.narrow)
        let layout = state.layout

        try await flow.read(Data(Self.splitRight.utf8), &state)
        let noted = state.picker
        try await flow.read(Data(Self.aDown.utf8), &state)

        let canvas = PaneCanvas.whole(columns: Self.narrow.columns, rows: Self.narrow.rows)
        var expected = WindowPicker()
        expected.note(PickerNotice(text: PaneText.noRoom))
        var typed = state.picker
        let pages = [expected, typed].map {
            var picker = $0
            return Data(PickerText.screen(picker.page(terminalRows: canvas.rows), on: canvas).utf8)
        }
        #expect(state.layout == layout)
        #expect(Self.agrees(state))
        #expect(noted.notice == PickerNotice(text: PaneText.noRoom))
        #expect(state.picker.notice == nil)
        #expect(state.picker.list.query == "a")
        #expect(terminal.written == pages)
        #expect(typed.page(terminalRows: canvas.rows).notice == nil)
    }

    @Test("in a launch list starting an app, no room to split is a notice and the start goes on")
    func noRoomInLaunchList() async throws {
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(in: terminal)
        var state = Self.kitty(start, in: Self.narrow)
        var launcher = LaunchPicker()
        launcher.listed([PaneRepliesTests.safari])
        let outcome = launcher.handle(.choose, terminalRows: Self.narrow.rows)
        state.launcher = launcher
        _ = try await flow.launchStep(outcome, &state)

        try await flow.read(Data(Self.splitRight.utf8), &state)

        let canvas = PaneCanvas.whole(columns: Self.narrow.columns, rows: Self.narrow.rows)
        var noted = try #require(state.launcher)
        let page = PickerText.screen(noted.page(terminalRows: canvas.rows), on: canvas)
        #expect(Self.agrees(state))
        #expect(noted.notice == PaneText.noRoom)
        #expect(noted.startingTarget == PaneRepliesTests.safari.target)
        #expect(state.picker.notice == nil)
        #expect(terminal.written.last == Data(page.utf8))
    }

    @Test("a refused split releases nothing")
    func refusedSplitReleasesNothing() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = try await Self.oneWindow(flow, start, in: Self.narrow)
        try await flow.read(Data(Self.aDown.utf8), &state)

        try await flow.read(Data(Self.splitRight.utf8), &state)
        try await flow.read(Data(Self.aRepeat.utf8), &state)

        let downs = [Self.key("a", phase: .down), Self.key("", phase: .down)]
        #expect(await Launch.sent(fake, state) == downs.map { .input(.key($0)) })
        #expect(state.layout.panes == [Self.one])
    }

    // Ids only go up in a run: once the last is used, no pane is added.
    @Test("a split whose pane can't be added changes nothing and releases nothing")
    func unaddedSplit() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let terminal = FakeTerminal(.size(ShowRig.fullSize))
        let (flow, start) = PickerRig.steps(over: fake, in: terminal)
        var state = try await Self.oneWindow(flow, start)
        let last = PaneID(UInt32.max - 1)
        let used = state.panes.add(last) && state.panes.remove(last)
        try #require(used)
        let layout = state.layout
        try await flow.read(Data(Self.aDown.utf8), &state)
        let before = terminal.written.count

        try await flow.read(Data(Self.splitRight.utf8), &state)

        #expect(state.layout == layout)
        #expect(Self.agrees(state))
        #expect(terminal.written.count == before)
        #expect(await Launch.sent(fake, state) == [.input(.key(Self.key("a", phase: .down)))])
    }

    // Review Focus 1.
    @Test("keys after prefix | in the same read go to the new pane's picker")
    func keysAfterSplit() async throws {
        let fake = FakeLink([], then: .staysOpen)
        let (flow, start) = PickerRig.steps(over: fake)
        var state = try await Self.oneWindow(flow, start)

        try await flow.read(Data((Self.splitRight + Self.abc).utf8), &state)

        #expect(state.panes.pane(Self.two)?.picker.list.query == "abc")
        #expect(state.panes.pane(Self.one)?.picker.list.query.isEmpty == true)
        #expect(await Launch.sent(fake, state) == [.resize(Self.leftPane), .listRequest(1)])
        PaneTicksTests.stopTicks(flow, &state)
    }

    // The only check that a run's `CLIEnvironment(splits:)` reaches the
    // readers. Legacy keys: Ctrl-] is 0x1D.
    @Test(
        "a run with splits on splits on prefix |; with splits off it doesn't",
        arguments: [SplitsSwitch.on, .off])
    func runSplits(_ splits: SplitsSwitch) async {
        let rig = PickerRig(splits: splits)
        async let outcome = rig.run()
        await rig.open()

        rig.terminal.type("\u{1D}|\u{1D}q")

        #expect(await outcome == ShowRig.quit)
        let canvas = PaneCanvas(PaneFixtures.right, in: PickerRig.fullTerminal)
        var picker = WindowPicker()
        let page = PaneTitle.pickerScreen(
            picker.page(terminalRows: canvas.rows), on: canvas, mark: .focused)
        #expect(rig.writtenText.contains(page) == (splits == .on))
    }
}

extension PaneSplitTests {
    // `start` in `size`, read in Kitty modes with splits on.
    static func kitty(_ start: ShowState, in size: TerminalSize = PickerRig.fullTerminal)
        -> ShowState
    {
        var state = start
        state.terminal = size
        state.modes = ShowRig.kitty
        state.splits = .on
        state.keys = PickerKeys(modes: ShowRig.kitty, splits: .on)
        return state
    }

    // `kitty(start, in: size)`, its one pane showing 42 with frame 1 drawn
    // whole (`drawFrames(_:_:)`).
    static func oneWindow(
        _ flow: ShowFlow, _ start: ShowState, in size: TerminalSize = PickerRig.fullTerminal
    ) async throws -> ShowState {
        let state = await PaneRig.showing(
            ShowRig.window, in: one, kitty(start, in: size), frame: Loop.frame(1))
        try await drawFrames(flow, state)
        return state
    }

    // Writes the frame each pane of `state` drew (`ShownWindow.sent`) whole
    // in its pane, as the flow draws a pane's first frame, with none of
    // its images to delete.
    static func drawFrames(_ flow: ShowFlow, _ state: ShowState) async throws {
        for id in state.panes.ids {
            let pane = try #require(state.panes.pane(id))
            guard let sent = pane.shown?.sent else {
                continue
            }

            let bytes = FrameDrawing.whole(
                sent.frame, at: sent.placement, band: pane.images,
                clearing: .ids(pane.images.ids(tiles: 0)))
            try await flow.write(try #require(bytes))
        }
    }

    // Whether the layout's panes are the set's, and its focus is the pane
    // the flow acts on: else an event would start on the wrong pane.
    static func agrees(_ state: ShowState) -> Bool {
        let panes = state.layout.panes.sorted { $0.rawValue < $1.rawValue }
        return panes == state.panes.ids && state.layout.focused == state.panes.current.id
    }

    // What drawing every pane of `state` again in `size` writes: every
    // image deleted and the screen cleared, then each pane in reading
    // order on its blank cells: a picker's page; a window's title row,
    // then its last frame drawn whole, with none of its images to delete.
    // Each title row takes its pane's mark (`PaneRig.mark(of:in:)`).
    static func redrawn(_ state: ShowState, in size: TerminalSize) throws -> [Data] {
        var writes = [wiped]
        for frame in state.layout.frames(in: size) {
            let pane = try #require(state.panes.pane(frame.id))
            let canvas = PaneCanvas(frame, in: size)
            let mark = PaneRig.mark(of: frame.id, in: state)
            guard let shown = pane.shown else {
                var picker = pane.picker
                let page = PaneTitle.pickerScreen(
                    picker.page(terminalRows: canvas.rows), on: canvas, mark: mark)
                writes.append(Data(page.utf8))
                continue
            }

            let last = try #require(shown.lastFrame)
            let placement = try #require(
                ShowGeometry.placement(
                    frameWidth: Int(last.width), frameHeight: Int(last.height), in: frame))
            let drawing = FrameDrawing.whole(
                last, at: placement, band: pane.images, clearing: .ids(pane.images.ids(tiles: 0)))
            writes += [Data(shown.titleRow(on: canvas, mark: mark).utf8), try #require(drawing)]
        }
        return writes
    }

    // Whether `writes` and `rects` pair up, and each write touches only
    // the cells of its rect in `size`.
    static func each(_ writes: ArraySlice<Data>, in rects: [CellRect], _ size: TerminalSize)
        -> Bool
    {
        writes.count == rects.count
            && zip(writes, rects).allSatisfy { DrawnCells($0, in: size).lie(in: $1) }
    }

    // How many of `writes` delete every image.
    static func deletesAll(_ writes: [Data]) -> Int {
        writes.filter { DrawnCells($0, in: PickerRig.fullTerminal).deletesEveryImage }.count
    }

    // Whether the images the terminal holds after all it was sent, read
    // in `state.terminal`, are exactly the tiles each pane counts on
    // screen (`ShowPane.placedTiles`).
    static func placedLive(_ state: ShowState, _ terminal: FakeTerminal) throws -> Bool {
        var placed: Set<UInt32> = []
        for id in state.panes.ids {
            let pane = try #require(state.panes.pane(id))
            placed.formUnion(pane.images.ids(tiles: pane.placedTiles))
        }
        return live(terminal, in: state.terminal) == placed
    }

    // The images the terminal holds after all it was sent, read in `size`.
    static func live(_ terminal: FakeTerminal, in size: TerminalSize) -> Set<UInt32> {
        DrawnCells(terminal.written.reduce(Data(), +), in: size).liveIDs
    }

    // Key a (key code 0) of window `windowID` going `phase`, with `text`.
    static func key(_ text: String, for windowID: UInt32 = 42, phase: KeyPhase = .up)
        -> KeyEvent
    {
        KeyEvent(windowID: windowID, keyCode: 0x00, text: text, modifiers: [], phase: phase)
    }
}
