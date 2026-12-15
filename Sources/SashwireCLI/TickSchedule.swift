import SashwireCore

/// How often each pane needs a tick, served by one ticker at the fastest
/// need (`interval`). Each pane counts the time its ticks have run up
/// since its need was set; it is due when that reaches its need, and that
/// much is taken off.
///
///     need(2 s, 1), need(3 s, 2)      the ticker runs at 2 s
///     tick() -> [1]                   (2 s: 1 has 0 s, 2 has 2 s)
///     tick() -> [1, 2]                (4 s: 1 has 0 s, 2 has 1 s)
///     tick() -> [1, 2]                (6 s: 1 has 0 s, 2 has 0 s)
struct TickSchedule {
    // A pane's need, and the time its ticks have run up towards it.
    private struct Need {
        let interval: Duration
        var elapsed: Duration = .zero
    }

    /// Each pane's need, by pane.
    private var needs: [PaneID: Need] = [:]

    /// The fastest need, which the ticker runs at; nil for none.
    var interval: Duration? {
        needs.values.map(\.interval).min()
    }

    /// Pane `pane`'s need; nil for none.
    func need(of pane: PaneID) -> Duration? {
        needs[pane]?.interval
    }

    /// Sets pane `pane`'s need to a tick every `interval`, counted from 0.
    mutating func need(_ interval: Duration, for pane: PaneID) {
        needs[pane] = Need(interval: interval)
    }

    /// Drops pane `pane`'s need; it is due no more.
    mutating func drop(_ pane: PaneID) {
        needs[pane] = nil
    }

    /// One tick of the ticker: `interval` more for every need. Returns the
    /// panes due, in order of their numbers, each with its need taken off
    /// its time; none while there is no need.
    mutating func tick() -> [PaneID] {
        guard let step = interval else {
            return []
        }

        var due: [PaneID] = []
        for pane in needs.keys.sorted(by: { $0.rawValue < $1.rawValue }) {
            needs[pane]?.elapsed += step
            guard let need = needs[pane], need.elapsed >= need.interval else {
                continue
            }

            needs[pane]?.elapsed -= need.interval
            due.append(pane)
        }
        return due
    }
}
