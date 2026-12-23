import SashwireCore

// Keeps a ring around Sashwire's row in System Settings while its switch
// is off and the row shows. If the row is scrolled away when it is first
// found, the page scrolls to it; after that, scrolling is the person's.
//
//     look ─→ row, switch off, in view ─→ ring ───────┐
//      ↑ └──→ row, otherwise ──────────→ no ring ─────┤ followInterval
//      ├──────────────────────────────────────────────┘
//      └────→ no row ──────────────────→ no ring ─────→ searchInterval
@MainActor
final class RowPointer {
    // 60 looks a second at a row already found, so the ring keeps up with
    // scrolling. Finding it reads the whole page, so that waits longer.
    private static let followInterval: Duration = .milliseconds(16)
    private static let searchInterval: Duration = .milliseconds(500)

    private let pointing: RowPointing
    private let layout: @MainActor () -> ScreenLayout
    private var looking: Task<Void, Never>?

    // Points with `pointing`, on the screens `layout` gives.
    init(pointing: RowPointing, layout: @escaping @MainActor () -> ScreenLayout) {
        self.pointing = pointing
        self.layout = layout
    }

    deinit {
        looking?.cancel()
    }

    // Starts looking for the row, unless it already does.
    func start() {
        guard looking == nil else {
            return
        }

        looking = Task { [pointing, layout] in
            await Self.look(with: pointing, layout: layout)
        }
    }

    // Stops looking, and takes the ring away.
    func stop() {
        looking?.cancel()
        looking = nil
        pointing.ring.hide()
    }

    // Looks until cancelled; a row read by then is dropped.
    private static func look(with pointing: RowPointing, layout: @MainActor () -> ScreenLayout)
        async
    {
        var found = false
        while true {
            let row = await pointing.rows.row()
            guard !Task.isCancelled else {
                return
            }

            mark(row, with: pointing.ring, layout: layout())
            if let row, !found {
                found = true
                if !row.isInView {
                    await pointing.rows.scrollToRow()
                }
            }

            do {
                try await pointing.sleeper.sleep(
                    for: row == nil ? searchInterval : followInterval)
            } catch {
                return
            }
        }
    }

    private static func mark(
        _ row: SettingsRow?, with ring: any RowRingShowing, layout: ScreenLayout
    ) {
        guard let row, row.state == .turnedOff, row.isInView else {
            ring.hide()
            return
        }

        let frame = HelperPlacement.appKitFrame(row.frame, primaryHeight: layout.primaryHeight)
        ring.show(around: frame, above: row.windowID)
    }
}
