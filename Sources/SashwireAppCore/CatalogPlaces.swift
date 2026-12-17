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
enum CatalogPlaces {
    // `catalog` with each window off screen that is a candidate
    // (`CatalogFilter.isCandidate(_:excludingBundleID:)`) placed, in the
    // same order. Each app is asked at most once whether it is hidden, and
    // a window is asked whether it is minimised only when its app isn't
    // hidden. Every other window passes through, and nothing is asked
    // about it.
    static func placed(
        _ catalog: [CatalogWindow],
        excludingBundleID ownBundleID: String,
        reads: any PlaceReading
    ) async -> [CatalogWindow] {
        var hiddenApps: [Int32: Bool] = [:]
        var placed: [CatalogWindow] = []
        placed.reserveCapacity(catalog.count)
        for window in catalog {
            guard !window.isOnScreen,
                CatalogFilter.isCandidate(window, excludingBundleID: ownBundleID)
            else {
                placed.append(window)
                continue
            }

            let isHidden: Bool
            if let known = hiddenApps[window.appPID] {
                isHidden = known
            } else {
                isHidden = await reads.isHidden(pid: window.appPID)
                hiddenApps[window.appPID] = isHidden
            }
            placed.append(await place(window, appIsHidden: isHidden, reads: reads))
        }
        return placed
    }

    // `window` placed as the list's windows are. The caller passes a
    // candidate, as `CatalogFilter.candidate(_:in:excludingBundleID:)`
    // finds one, so this doesn't check again. A window on screen passes
    // through, and nothing is asked.
    static func placed(_ window: CatalogWindow, reads: any PlaceReading) async -> CatalogWindow {
        guard !window.isOnScreen else {
            return window
        }

        let isHidden = await reads.isHidden(pid: window.appPID)
        return await place(window, appIsHidden: isHidden, reads: reads)
    }

    // `window` with its place: `.hiddenApp` when its app is hidden, with
    // nothing more asked; otherwise `.dock` when it is minimised, and
    // `.otherSpace` when it isn't or Accessibility can't say.
    private static func place(
        _ window: CatalogWindow,
        appIsHidden: Bool,
        reads: any PlaceReading
    ) async -> CatalogWindow {
        guard !appIsHidden else {
            return window.moved(to: .hiddenApp)
        }

        let target = FocusTarget(pid: window.appPID, windowID: window.id)
        switch await reads.minimisedState(of: target) {
        case .minimised:
            return window.moved(to: .dock)
        case .notMinimised, .unknown:
            return window.moved(to: .otherSpace)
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
