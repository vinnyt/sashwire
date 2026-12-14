import SashwireCore
import Testing

@testable import SashwireCLI

@Suite("Pane set")
struct PaneSetTests {
    // Window `id` of Notes, shown from the command line, waiting for the
    // app's new window or not as `follow` says.
    private static func shown(_ id: UInt32, follow: FollowStage? = nil) -> ShownWindow {
        let entry = WindowEntry(id: id, title: "Groceries", width: 800, height: 600)
        var shown = ShownWindow(
            window: ResolvedWindow(app: AppFixtures.app("Notes", windows: [entry]), window: entry),
            origin: .command, forwarder: InputForwarder(windowID: id, keyboard: .legacy))
        shown.follow = follow
        return shown
    }

    // Panes 1 and 2, pane 1 current, showing what `first` and `second` say.
    private static func two(_ first: ShownWindow?, _ second: ShownWindow?) -> PaneSet {
        var panes = PaneSet()
        panes.current.shown = first
        _ = panes.add(PaneID(2))
        _ = panes.act(on: PaneID(2))
        panes.current.shown = second
        _ = panes.act(on: ShowPane.firstID)
        return panes
    }

    @Test("a run starts with pane 1, current, in the lowest band")
    func starts() {
        let panes = PaneSet()

        #expect(panes.ids == [ShowPane.firstID])
        #expect(panes.current.id == ShowPane.firstID)
        #expect(panes.current.images == .lowest)
        #expect(panes.nextID == PaneID(2))
    }

    @Test("a new pane takes the lowest free band and its id is never used again")
    func adds() throws {
        let second = try #require(ImageBand(index: 1))
        var panes = PaneSet()
        let added = panes.add(PaneID(2))
        let band = panes.pane(PaneID(2))?.images
        let again = panes.add(PaneID(2))
        let removed = panes.remove(PaneID(2))
        let afterRemove = panes.add(PaneID(2))
        let next = panes.add(PaneID(3))

        #expect(added && band == second)
        #expect(!again)
        #expect(removed && !afterRemove)
        #expect(next)
        #expect(panes.pane(PaneID(3))?.images == second)
        #expect(panes.nextID == PaneID(4))
    }

    // Pane 1 goes, pane 2 current: band 0 is free again.
    @Test("a band no pane holds is free, the lowest included")
    func freesLowest() {
        var panes = PaneSet()
        _ = panes.add(PaneID(2))
        _ = panes.act(on: PaneID(2))
        _ = panes.remove(ShowPane.firstID)
        let added = panes.add(PaneID(3))

        #expect(added)
        #expect(panes.pane(PaneID(3))?.images == .lowest)
    }

    // Ids only go up, so the ids an add passed over count as used.
    @Test("an id below the next one can't be added")
    func idsGoUp() {
        var panes = PaneSet()
        let zero = panes.add(PaneID(0))
        let five = panes.add(PaneID(5))
        let three = panes.add(PaneID(3))

        #expect(!zero)
        #expect(five)
        #expect(!three)
        #expect(panes.ids == [ShowPane.firstID, PaneID(5)])
        #expect(panes.nextID == PaneID(6))
    }

    @Test("the last id can't be added, as no id comes after it")
    func lastID() {
        var panes = PaneSet()
        let last = panes.add(PaneID(.max))
        let beforeLast = panes.add(PaneID(.max - 1))
        let next = panes.nextID
        let atNext = panes.add(next)

        #expect(!last)
        #expect(beforeLast)
        #expect(next == PaneID(.max))
        #expect(!atNext)
        #expect(panes.ids == [ShowPane.firstID, PaneID(.max - 1)])
    }

    @Test("acting on a pane swaps it in; an unknown id changes nothing")
    func acts() {
        var panes = PaneSet()
        _ = panes.add(PaneID(2))
        let acted = panes.act(on: PaneID(2))
        let swapped = panes.current.id
        let ids = panes.ids
        let unknown = panes.act(on: PaneID(9))

        #expect(acted && swapped == PaneID(2))
        #expect(ids == [ShowPane.firstID, PaneID(2)])
        #expect(!unknown)
        #expect(panes.current.id == PaneID(2))
    }

    @Test("acting on the current pane keeps it")
    func actsOnCurrent() {
        var panes = PaneSet()
        panes.current.shown = Self.shown(42)
        let acted = panes.act(on: ShowPane.firstID)

        #expect(acted)
        #expect(panes.current.id == ShowPane.firstID)
        #expect(panes.current.shown?.window.window.id == 42)
    }

    // What pane 2 shows stays with it while pane 1 is acted on.
    @Test("a pane keeps what it shows while another is current")
    func keepsShown() {
        let panes = Self.two(Self.shown(42), Self.shown(7))

        #expect(panes.current.shown?.window.window.id == 42)
        #expect(panes.pane(PaneID(2))?.shown?.window.window.id == 7)
        #expect(panes.pane(ShowPane.firstID)?.shown?.window.window.id == 42)
        #expect(panes.pane(PaneID(9)) == nil)
    }

    @Test("the current pane can't be removed")
    func keepsCurrent() {
        var panes = PaneSet()
        _ = panes.add(PaneID(2))
        let removed = panes.remove(panes.current.id)

        #expect(!removed)
        #expect(panes.ids == [ShowPane.firstID, PaneID(2)])
    }

    @Test("a pane the set lacks can't be removed")
    func removesUnknown() {
        var panes = PaneSet()
        let removed = panes.remove(PaneID(9))

        #expect(!removed)
        #expect(panes.ids == [ShowPane.firstID])
    }

    @Test("framing skips a window that closed and waits for the app's new one")
    func framing() {
        let panes = Self.two(Self.shown(42), Self.shown(7, follow: .waiting(ticks: 0)))

        #expect(panes.showing(7) == PaneID(2))
        #expect(panes.framing(7) == nil)
        #expect(panes.framedWindows == [42])
    }

    @Test("a window no pane shows has no pane")
    func showsNone() {
        let panes = Self.two(Self.shown(42), nil)

        #expect(panes.showing(7) == nil)
        #expect(panes.framing(7) == nil)
        #expect(panes.framing(42) == ShowPane.firstID)
        #expect(panes.framedWindows == [42])
    }

    // One pane waits on window 7's follow while the other shows it again:
    // the app's answers about 7 are for the one that has its frames.
    @Test(
        "of two panes showing one window, the one not waiting shows it",
        arguments: [(1, 2), (2, 1)] as [(UInt32, UInt32)])
    func prefersFraming(waiting: UInt32, framing: UInt32) {
        let closed = Self.shown(7, follow: .waiting(ticks: 0))
        let panes =
            waiting == 1 ? Self.two(closed, Self.shown(7)) : Self.two(Self.shown(7), closed)

        #expect(panes.showing(7) == PaneID(framing))
        #expect(panes.framing(7) == PaneID(framing))
        #expect(panes.framedWindows == [7])
    }

    // What pane 1 does with window 7, which pane 2 asks about.
    enum Premise: CaseIterable, Sendable {
        // Keeps showing it, with its frames.
        case keeps

        // Lets it go, back in its picker.
        case letsGo

        // Waits for the app's new window since 7 closed.
        case waits

        // Shows another window in its place.
        case showsAnother

        // Closes, still showing it.
        case closes
    }

    @Test(
        "a question goes once the pane it names no longer has the window's frames",
        arguments: Premise.allCases)
    func dropsStale(_ premise: Premise) {
        let first: ShownWindow? =
            switch premise {
            case .keeps, .closes: Self.shown(7)
            case .letsGo: nil
            case .waits: Self.shown(7, follow: .waiting(ticks: 0))
            case .showsAnother: Self.shown(42)
            }
        var panes = Self.two(first, nil)
        let question = SameWindowQuestion(window: Self.shown(7).window, other: ShowPane.firstID)
        _ = panes.act(on: PaneID(2))
        panes.current.question = question
        if premise == .closes {
            _ = panes.remove(ShowPane.firstID)
        }
        let drops = premise != .keeps

        let dropped = panes.dropStaleQuestions()

        #expect(dropped == (drops ? [PaneID(2)] : []))
        #expect(panes.pane(PaneID(2))?.question == (drops ? nil : question))
    }
}
