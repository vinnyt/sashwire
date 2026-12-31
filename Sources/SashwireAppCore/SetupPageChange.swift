/// What a new page changes in the setup window, so the window can animate
/// from the page it shows to the next.
public struct SetupPageChange: Equatable, Sendable {
    /// The steps the new page ticks off, in order.
    public let finished: [SetupStep]

    /// The steps whose card looks the same on both pages, in order: at
    /// most it moves.
    public let unchanged: [SetupStep]

    /// The change from `old`, the page on screen, to `new`.
    public init(from old: SetupPage, to new: SetupPage) {
        // Each row beside its step's row on the old page, if it had one.
        let pairs = new.rows.map { row in (row, old.rows.first { $0.step == row.step }) }
        finished = pairs.compactMap { row, before in
            let ticked = row.mark == .done && before != nil && before?.mark != .done
            return ticked ? row.step : nil
        }

        // The current step's card also holds the panel.
        let samePanel = old.panel == new.panel
        unchanged = pairs.compactMap { row, before in
            row == before && (row.mark != .current || samePanel) ? row.step : nil
        }
    }
}
