import SashwireCore

// A share that passed the checks: the window, how to capture it, the
// display it is captured on and the pane.
struct SharePlan {
    let window: CatalogWindow
    let config: CaptureConfig
    let display: DisplayInfo
    let pane: PixelSize
}

// Checks a `show` and plans the share it asks for: the pane must have
// pixels, remote viewing must be on and setup finished, and the window
// must be one `CatalogFilter` would list, placed where it can be
// captured. `ShareController` starts the share it plans.
struct SharePlanner: Sendable {
    private let dependencies: SessionDependencies
    private let gate: SetupGate

    init(dependencies: SessionDependencies, gate: SetupGate) {
        self.dependencies = dependencies
        self.gate = gate
    }

    // The share `request` asks for, once every check passes.
    func plan(_ request: PaneSize) async throws(Refusal) -> SharePlan {
        let pane = try Self.usableSize(of: request)
        guard dependencies.settings.remoteViewing() == .allowed else {
            throw Refusal(reply: SessionReplies.remoteViewingOff)
        }

        try gate.require()
        let window = try await listedWindow(request.windowID)
        let placed = try await placement(of: window.id, in: pane)
        return SharePlan(window: window, config: placed.config, display: placed.display, pane: pane)
    }

    // The size of `pane`, which must have pixels. A side beyond the largest
    // frame counts as the largest frame: capture never upscales, so the
    // frame is the same, and the geometry gets a size it accepts.
    static func usableSize(of pane: PaneSize) throws(Refusal) -> PixelSize {
        guard pane.pixelWidth > 0, pane.pixelHeight > 0 else {
            throw Refusal(reply: SessionReplies.emptyPane)
        }

        let largest = WireLimits.maxFrameDimension
        return PixelSize(
            width: min(Int(pane.pixelWidth), largest), height: min(Int(pane.pixelHeight), largest))
    }

    // Window `windowID`, if `CatalogFilter` would list it.
    private func listedWindow(_ windowID: UInt32) async throws(Refusal) -> CatalogWindow {
        let catalog: [CatalogWindow]
        do throws(CatalogError) {
            catalog = try await dependencies.catalog.windows()
        } catch {
            throw Refusal(reply: SessionReplies.listing(error))
        }

        let ownBundleID = dependencies.ownBundleID
        guard
            let window = CatalogFilter.window(windowID, in: catalog, excludingBundleID: ownBundleID)
        else {
            throw Refusal(reply: SessionReplies.noSuchWindow(windowID))
        }

        return window
    }

    // How to capture window `windowID` where it is now into `pane`, and
    // the display it is captured on.
    private func placement(of windowID: UInt32, in pane: PixelSize) async throws(Refusal)
        -> (config: CaptureConfig, display: DisplayInfo)
    {
        let snapshot: WindowSnapshot?
        do throws(CatalogError) {
            snapshot = try await dependencies.reader.snapshot(windowID: windowID)
        } catch {
            throw Refusal(reply: SessionReplies.placing(error))
        }

        guard let snapshot,
            let config = CaptureGeometry.configuration(
                window: snapshot.frame, displays: snapshot.displays, pane: pane),
            let display = snapshot.displays.first(where: { $0.id == config.displayID })
        else {
            throw Refusal(reply: SessionReplies.noSuchWindow(windowID))
        }

        return (config, display)
    }
}
