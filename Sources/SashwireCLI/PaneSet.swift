import SashwireCore

/// The session's panes by id: the current one, which the flow acts on,
/// and the others. Each event starts on the focused pane; routing then
/// acts on the pane the event belongs to (`act(on:)`).
///
/// Ids only go up in a run, so none is used twice. Each pane draws with
/// the lowest image band no other pane held when it was added.
struct PaneSet {
    /// The pane the flow acts on: `ShowState.shown`, `picker` and
    /// `launcher` are its. Change it through its members: its id is how
    /// the set knows it.
    var current = ShowPane(id: ShowPane.firstID, images: .lowest)

    /// Every pane but `current`, by id. Kept apart from it, so reading
    /// the current pane needs no optional.
    private var others: [PaneID: ShowPane] = [:]

    /// The next id never used in this run. Every id below it counts as
    /// used, including one an `add` passed over.
    private(set) var nextID = PaneID(ShowPane.firstID.rawValue + 1)

    /// A run's panes: pane 1 alone, current, drawing with the lowest band
    /// as 1.1 does.
    init() {}

    /// Every pane's id, `current`'s included, in order of their numbers.
    var ids: [PaneID] {
        ([current.id] + others.keys).sorted { $0.rawValue < $1.rawValue }
    }

    /// The windows whose frames the panes have: each one a pane shows,
    /// except one that closed while its pane waits for the app's new one.
    var framedWindows: Set<UInt32> {
        Set(all.compactMap(Self.framed(by:)))
    }

    /// Pane `id`, current or not; nil when the set has none.
    func pane(_ id: PaneID) -> ShowPane? {
        id == current.id ? current : others[id]
    }

    /// Makes pane `id` the current one; the one that was current joins
    /// the others. True for the current pane too, which stays. False,
    /// changing nothing, for an id the set lacks.
    mutating func act(on id: PaneID) -> Bool {
        guard id != current.id else {
            return true
        }
        guard let pane = others.removeValue(forKey: id) else {
            return false
        }

        others[current.id] = current
        current = pane
        return true
    }

    /// Adds pane `id`, showing nothing, with the lowest band no pane
    /// holds; `nextID` then comes after it. False, changing nothing, for
    /// an id below `nextID`, for `UInt32.max`, which no id comes after, or
    /// when every band is held.
    mutating func add(_ id: PaneID) -> Bool {
        guard id.rawValue >= nextID.rawValue, id.rawValue < UInt32.max, let band = freeBand else {
            return false
        }

        others[id] = ShowPane(id: id, images: band)
        nextID = PaneID(id.rawValue + 1)
        return true
    }

    /// Takes pane `id` out of the set. False, changing nothing, for
    /// `current`, which the flow acts on, or an id the set lacks.
    mutating func remove(_ id: PaneID) -> Bool {
        others.removeValue(forKey: id) != nil
    }

    /// The pane that shows window `windowID`, even one that waits for the
    /// app's new window since it closed; nil when no pane shows it. When
    /// one pane waits on the window and another shows it again, it is the
    /// one that has its frames (`framing(_:)`), as the app's answers about
    /// the window are for that one.
    func showing(_ windowID: UInt32) -> PaneID? {
        framing(windowID) ?? all.first { $0.shown?.window.window.id == windowID }?.id
    }

    /// The pane that shows window `windowID` and has its frames: not one
    /// that waits for the app's new window since it closed. Nil for none.
    func framing(_ windowID: UInt32) -> PaneID? {
        all.first { Self.framed(by: $0) == windowID }?.id
    }

    /// Whether a pane other than `current` has window `windowID`'s frames
    /// (`framing(_:)`): it shows the window, and isn't waiting for the
    /// app's new one since it closed.
    func framedElsewhere(_ windowID: UInt32) -> Bool {
        all.contains { $0.id != current.id && Self.framed(by: $0) == windowID }
    }

    /// The windows the panes other than `pane` show, including one a pane
    /// waits on since it closed (`showing(_:)`): those the hint and the
    /// follow pass over.
    func windows(besides pane: PaneID) -> Set<UInt32> {
        Set(all.filter { $0.id != pane }.compactMap { $0.shown?.window.window.id })
    }

    /// Drops every question whose premise has gone: the pane it names no
    /// longer has the window's frames (`framing(_:)`), as that pane
    /// closed, let the window go or waits for the app's new one. Returns
    /// the ids of the panes that asked them, in order of their numbers.
    mutating func dropStaleQuestions() -> [PaneID] {
        let stale = all.filter { isStale($0.question) }.map(\.id)
        for id in stale {
            if id == current.id {
                current.question = nil
            } else {
                others[id]?.question = nil
            }
        }
        return stale
    }

    // Every pane, in the order of `ids`.
    private var all: [ShowPane] {
        ids.compactMap { pane($0) }
    }

    // The lowest band no pane holds; nil when every band is held. As n
    // panes hold n bands, one of the first n + 1 is free, if they exist.
    private var freeBand: ImageBand? {
        let held = Set(all.map(\.images))
        return (0...UInt32(held.count)).lazy.compactMap(ImageBand.init(index:)).first {
            !held.contains($0)
        }
    }

    // Whether `question` names a pane that no longer has its window's
    // frames; false for none.
    private func isStale(_ question: SameWindowQuestion?) -> Bool {
        guard let question else {
            return false
        }

        return framing(question.window.window.id) != question.other
    }

    // The window whose frames `pane` has: the one it shows, unless that
    // closed and the pane waits for the app's new one.
    private static func framed(by pane: ShowPane) -> UInt32? {
        guard let shown = pane.shown, !shown.waitsForFollow else {
            return nil
        }

        return shown.window.window.id
    }
}
