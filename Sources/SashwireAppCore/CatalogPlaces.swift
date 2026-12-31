import SashwireCore

/// Where each window off screen is: in the Dock, of a hidden app, or on
/// another Space. ScreenCaptureKit only says a window is off screen, so
/// the catalog marks each such window `.otherSpace`; this asks
/// `PlaceReading` the rest.
///
/// A window whose app is hidden is `.hiddenApp`, minimised or not: showing
/// it unhides the app, so every window of the app shows. Otherwise a
/// minimised window is `.dock`, and any other, or one Accessibility can't
/// tell, stays `.otherSpace`.
///
/// Showing a window off screen acts on its app, so a window whose app
/// macOS doesn't let Sashwire control stays `.otherSpace` too, and nothing
/// is asked about it.
enum CatalogPlaces {
    // Some windows of the app with process ID `pid`: their indices in the
    // catalog, in catalog order.
    private typealias AppWindows = (pid: Int32, indices: [Int])

    // `catalog`, in the same order, with the windows off screen the list
    // has room for placed: the candidates
    // (`CatalogFilter.isCandidate(_:excludingBundleID:)`) of apps whose
    // bundle IDs `control` grants that fit `WireLimits.maxListWindows`
    // after the candidates on screen, in catalog order. Apps are read in the order of their first such window:
    // whether each is hidden, then, unless it is, its windows' minimised
    // states in one read. Once the task is cancelled, no further app is
    // read. Every window not placed passes through unchanged.
    //
    // For example, with 4,094 candidates on screen, only the first two
    // windows off screen are placed, both from one read if one app has
    // them; the others stay `.otherSpace` and aren't listed in Part 1.
    static func placed(
        _ catalog: [CatalogWindow],
        excludingBundleID ownBundleID: String,
        reads: any PlaceReading,
        control: (String) -> Permission
    ) async -> [CatalogWindow] {
        var placed = catalog
        let apps = appsToPlace(in: catalog, excludingBundleID: ownBundleID, control: control)
        for app in apps {
            guard !Task.isCancelled else {
                break
            }

            let windows = app.indices.map { catalog[$0] }
            let places = await places(of: windows, pid: app.pid, reads: reads)
            for (index, place) in zip(app.indices, places) {
                placed[index] = catalog[index].moved(to: place)
            }
        }
        return placed
    }

    // `window` placed as the list's windows are, asking about it alone.
    // The caller passes a candidate, as
    // `CatalogFilter.candidate(_:in:excludingBundleID:)` finds one, so this
    // doesn't check again. A window on screen, or of an app `control`
    // doesn't grant, passes through, and nothing is asked.
    static func placed(
        _ window: CatalogWindow, reads: any PlaceReading, control: (String) -> Permission
    ) async -> CatalogWindow {
        guard !window.isOnScreen, control(window.bundleID) == .granted else {
            return window
        }

        let isHidden = await reads.isHidden(pid: window.appPID)
        guard !isHidden else {
            return window.moved(to: .hiddenApp)
        }

        let target = FocusTarget(pid: window.appPID, windowID: window.id)
        return window.moved(to: place(for: await reads.minimisedState(of: target)))
    }

    // The windows off screen `placed(_:excludingBundleID:reads:control:)`
    // places, by app, apps in the order of their first window. Each app's
    // control is asked once.
    private static func appsToPlace(
        in catalog: [CatalogWindow],
        excludingBundleID ownBundleID: String,
        control: (String) -> Permission
    ) -> [AppWindows] {
        let candidates = catalog.indices.filter { index in
            CatalogFilter.isCandidate(catalog[index], excludingBundleID: ownBundleID)
        }
        let onScreen = candidates.count { catalog[$0].isOnScreen }
        let room = max(WireLimits.maxListWindows - onScreen, 0)
        let offScreen = candidates.filter { !catalog[$0].isOnScreen }
        let granted = Set(offScreen.map { catalog[$0].bundleID }).filter { control($0) == .granted }
        let away = offScreen.filter { granted.contains(catalog[$0].bundleID) }.prefix(room)

        var apps: [AppWindows] = []
        var positions: [Int32: Int] = [:]
        for index in away {
            let pid = catalog[index].appPID
            if let position = positions[pid] {
                apps[position].indices.append(index)
            } else {
                positions[pid] = apps.count
                apps.append((pid: pid, indices: [index]))
            }
        }
        return apps
    }

    // The places of `windows`, all of app `pid`, in order: each
    // `.hiddenApp` when the app is hidden, with nothing more asked;
    // otherwise from one read of their minimised states, where a window
    // the read leaves out counts as `.unknown`.
    private static func places(
        of windows: [CatalogWindow],
        pid: Int32,
        reads: any PlaceReading
    ) async -> [WindowPlace] {
        let isHidden = await reads.isHidden(pid: pid)
        guard !isHidden else {
            return windows.map { _ in .hiddenApp }
        }

        let targets = windows.map { FocusTarget(pid: pid, windowID: $0.id) }
        let states = await reads.minimisedStates(of: targets)
        return windows.map { place(for: states[$0.id] ?? .unknown) }
    }

    // `.dock` for a minimised window; otherwise `.otherSpace`, also when
    // Accessibility can't say.
    private static func place(for state: MinimisedState) -> WindowPlace {
        switch state {
        case .minimised:
            .dock
        case .notMinimised, .unknown:
            .otherSpace
        }
    }
}

extension CatalogWindow {
    // This window, with `place` in place of its own.
    fileprivate func moved(to place: WindowPlace) -> CatalogWindow {
        CatalogWindow(
            id: id, layer: layer, appPID: appPID, bundleID: bundleID, appName: appName,
            title: title, frame: frame, place: place)
    }
}
