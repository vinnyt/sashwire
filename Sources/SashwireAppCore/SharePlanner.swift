import SashwireCore

// A share that passed the checks: the window, how to capture it, the
// display it is captured on and the pane. The window was brought onto the
// Mac's screen for it (`WindowBringer`); its `place` is where it came
// from, nil when it was on screen already.
struct SharePlan {
    let window: CatalogWindow
    let config: CaptureConfig
    let display: DisplayInfo
    let pane: PixelSize

    // The window, as its app's.
    var target: FocusTarget {
        FocusTarget(pid: window.appPID, windowID: window.id)
    }
}

// Checks a `show` and plans the share it asks for: the pane must have
// pixels, remote viewing must be on and setup finished, and the window
// must be one `CatalogFilter` would list, placed where it can be
// captured. A window that isn't on the Mac's screen is brought there
// first, but only when the show says the person agreed.
// `ShareController` starts the share it plans.
struct SharePlanner: Sendable {
    private let dependencies: SessionDependencies
    private let gate: SetupGate

    // Its state is in `BroughtWindows`, which every bringer of the server
    // shares through the dependencies.
    private let bringer: WindowBringer

    init(dependencies: SessionDependencies, gate: SetupGate) {
        self.dependencies = dependencies
        self.gate = gate
        bringer = WindowBringer(using: dependencies.bringingHere)
    }

    // The share `request` asks for, once every check passes. The checks
    // only read. A window off screen is then refused unless the request
    // says the person agreed, so nothing on the Mac changes without that;
    // with it, the window is brought here, and sent back if the plan
    // fails after that. Every window shown joins `BroughtWindows` here;
    // the plan's share leaves it once it stops.
    func plan(_ request: PaneSize) async throws(Refusal) -> SharePlan {
        let pane = try Self.usableSize(of: request)
        guard dependencies.settings.remoteViewing() == .allowed else {
            throw Refusal(reply: SessionReplies.remoteViewingOff)
        }

        try gate.require()
        let window = try await listedWindow(request.windowID)
        guard window.place == nil || request.bringHere == .agreed else {
            throw Refusal(reply: SessionReplies.notAgreed)
        }

        let brought = try await bringer.bring(window)
        guard let placed = Self.placement(of: brought.snapshot, in: pane) else {
            await bringer.leave(FocusTarget(pid: window.appPID, windowID: window.id))
            throw Refusal(reply: SessionReplies.noSuchWindow(window.id))
        }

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

    // Window `windowID`, with its place, if `CatalogFilter` would list it.
    // Only a candidate off screen is placed, which only reads, and only
    // when its app may be controlled, as bringing it here acts on the app.
    private func listedWindow(_ windowID: UInt32) async throws(Refusal) -> CatalogWindow {
        let catalog: [CatalogWindow]
        do throws(CatalogError) {
            catalog = try await dependencies.catalog.windows()
        } catch {
            throw Refusal(reply: SessionReplies.listing(error))
        }

        let ownBundleID = dependencies.ownBundleID
        guard
            let candidate = CatalogFilter.candidate(
                windowID, in: catalog, excludingBundleID: ownBundleID)
        else {
            throw Refusal(reply: SessionReplies.noSuchWindow(windowID))
        }

        let placed = await CatalogPlaces.placed(
            candidate, reads: dependencies.places, control: dependencies.permissions.control)
        guard
            let window = CatalogFilter.window(
                windowID, in: [placed], excludingBundleID: ownBundleID)
        else {
            throw Refusal(reply: SessionReplies.noSuchWindow(windowID))
        }

        return window
    }

    // How to capture the window at `snapshot` into `pane`, and the display
    // it is captured on; nil when it can't be captured there.
    private static func placement(of snapshot: WindowSnapshot, in pane: PixelSize)
        -> (config: CaptureConfig, display: DisplayInfo)?
    {
        guard
            let config = CaptureGeometry.configuration(
                window: snapshot.frame, displays: snapshot.displays, pane: pane),
            let display = snapshot.displays.first(where: { $0.id == config.displayID })
        else {
            return nil
        }

        return (config, display)
    }
}
