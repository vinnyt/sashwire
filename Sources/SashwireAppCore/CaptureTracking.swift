import SashwireCore

/// What to do about a shared window after reading where it is.
public enum TrackingAction: Equatable, Sendable {
    /// Keep capturing as now.
    case unchanged

    /// Capture with this configuration from now on.
    case reconfigure(CaptureConfig)

    /// The window was closed: end the capture.
    case closed

    /// The window can't be captured on the same display: end the capture.
    case leftDisplay
}

/// Decides how capture follows a shared window.
public enum CaptureTracking {
    /// What to do when capture runs as `current`, the window is at
    /// `snapshot` (nil: gone), the pane is `pane` and `panel` is the panel
    /// or sheets shown with the window (`PanelMatching`), if any.
    ///
    /// The window is placed with `CaptureGeometry.configuration`, the crop
    /// widened to cover a sheet's frames. While it is widened, every other
    /// window of the app below the menu level (`WindowLevel.menu`) that
    /// reaches outside the window's and the sheets' frames (within
    /// `WindowMatching.frameTolerance`) is left out of the capture, so the
    /// widened crop never shows it; one lying inside them shows, as in the
    /// plain picture. An Open or Save panel is instead captured with every
    /// other window of the app below the menu level left out, so its
    /// menus, pop-up lists and completion lists show, and shown centred
    /// over a backdrop of the window (`CaptureGeometry.panelConfiguration`);
    /// until the capture lists each of its windows, the window is captured
    /// alone.
    /// The app's open menus that count (`menus(at:with:)`), on the
    /// window's display, that reach past the window and its sheets, or
    /// past the panel, widen the crop to cover them too, the window's
    /// picture as a sheet does. Then every other window of the app, at any
    /// level, reaching past the window and its sheets, or past the panel,
    /// is left out: another document's menu, a tooltip, or a window inside
    /// a menu. While a menu that counts stays open, a picture grown over
    /// menus keeps at least its crop: it shrinks once they all close.
    /// Placed on another display, or not at all (on no display, or no
    /// size fits `pane`), the window has left the display: a capture
    /// covers one display, so it ends rather than follow the window.
    /// Otherwise a configuration other than `current` is applied.
    public static func action(
        current: CaptureConfig, snapshot: WindowSnapshot?, pane: PixelSize,
        panel: PanelMatch? = nil
    ) -> TrackingAction {
        guard let snapshot else {
            return .closed
        }

        // Sheets and menus widen the crop; an Open or Save panel is shown
        // on its own, with its menus.
        let sheets = panel.map { $0.kind == .sheet ? $0.frames : [] } ?? []
        let kept = [snapshot.frame] + sheets
        let menus = OpenMenus.counted(in: snapshot.appWindows, touching: kept)
        let held = menus.isEmpty || current.panel != nil ? [] : crop(of: current, snapshot)
        let shown = sheets + reaching(onDisplay(menus, of: snapshot) + held, past: kept)
        guard
            let placed = CaptureGeometry.configuration(
                window: snapshot.frame, displays: snapshot.displays, pane: pane,
                including: shown),
            placed.displayID == current.displayID
        else {
            return .leftDisplay
        }

        let hidden = shown.isEmpty ? [] : outside(kept, of: snapshot, but: menus)
        let next =
            shownAlone(panel, over: snapshot, pane: pane, current: current)
            ?? placed.filtered(.app(excluding: hidden.map(\.windowID).sorted()))
        return next == current ? .unchanged : .reconfigure(next)
    }

    /// The app's open menus at `snapshot` that count (`OpenMenus`) with
    /// `panel`: with an Open or Save panel, those touching it; otherwise
    /// those touching the window or its sheets.
    static func menus(at snapshot: WindowSnapshot, with panel: PanelMatch?) -> [AppWindow] {
        let anchors =
            switch panel?.kind {
            case .panel?: panel?.frames ?? []
            case .sheet?: [snapshot.frame] + (panel?.frames ?? [])
            case nil: [snapshot.frame]
            }
        return OpenMenus.counted(in: snapshot.appWindows, touching: anchors)
    }

    // The frames of `menus` on the display showing most of the window at
    // `snapshot`.
    private static func onDisplay(_ menus: [AppWindow], of snapshot: WindowSnapshot) -> [Rect] {
        let displayID = CaptureGeometry.displayID(
            showingMost: snapshot.frame, among: snapshot.displays)
        return menus.map(\.frame).filter { menu in
            CaptureGeometry.displayID(showingMost: menu, among: snapshot.displays) == displayID
        }
    }

    // What `current` captures, in global points, at `snapshot`'s displays.
    private static func crop(of current: CaptureConfig, _ snapshot: WindowSnapshot) -> [Rect] {
        guard let display = snapshot.displays.first(where: { $0.id == current.displayID }) else {
            return []
        }

        let origin = display.frame.origin
        let source = current.sourceRect
        let global = Point(x: origin.x + source.origin.x, y: origin.y + source.origin.y)
        return [Rect(origin: global, size: source.size)]
    }

    // `menus` that reach past every frame of `kept`, within
    // `WindowMatching.frameTolerance`.
    private static func reaching(_ menus: [Rect], past kept: [Rect]) -> [Rect] {
        menus.filter { menu in
            !kept.contains { within(menu, $0) }
        }
    }

    // How to capture `panel`, if it is an Open or Save panel, alone: the
    // app's windows but for those below the menu level that aren't the
    // panel's, and those above reaching past it that aren't menus that
    // count, the crop covering the panel and the menus reaching past it
    // (with `current`'s crop while one stays open). Its windows are found
    // among the app's by number, or by frame where Accessibility gave none
    // (`PanelMatch.contains`). Nil for a sheet, for no panel, and for a
    // panel the capture doesn't list or can't place.
    private static func shownAlone(
        _ panel: PanelMatch?, over snapshot: WindowSnapshot, pane: PixelSize,
        current: CaptureConfig
    ) -> CaptureConfig? {
        guard let panel, panel.kind == .panel else {
            return nil
        }

        let own = snapshot.appWindows.filter { panel.contains($0.windowID, at: $0.frame) }
        guard panel.isEachListed(in: own.map { ($0.windowID, $0.frame) }) else {
            return nil
        }

        let menus = menus(at: snapshot, with: panel)
        let held = menus.isEmpty || current.panel == nil ? [] : crop(of: current, snapshot)
        let past = outside(panel.frames, of: snapshot, but: menus)
        let others = snapshot.appWindows.filter { window in
            !own.contains(window) && (window.layer < WindowLevel.menu || past.contains(window))
        }
        let config = CaptureGeometry.panelConfiguration(
            panel: panel.frames
                + reaching(onDisplay(menus, of: snapshot) + held, past: panel.frames),
            over: snapshot.frame, displays: snapshot.displays, pane: pane)
        return config?.filtered(.app(excluding: others.map(\.windowID).sorted()))
    }

    // The app's windows at `snapshot` reaching outside every frame of
    // `kept`, at any level, but for `menus`.
    private static func outside(
        _ kept: [Rect], of snapshot: WindowSnapshot, but menus: [AppWindow]
    ) -> [AppWindow] {
        snapshot.appWindows.filter { window in
            !menus.contains(window) && !kept.contains { within(window.frame, $0) }
        }
    }

    // Whether `inner` lies inside `outer`, within
    // `WindowMatching.frameTolerance` on each side.
    private static func within(_ inner: Rect, _ outer: Rect) -> Bool {
        let tolerance = WindowMatching.frameTolerance
        return inner.origin.x >= outer.origin.x - tolerance
            && inner.origin.y >= outer.origin.y - tolerance
            && inner.origin.x + inner.size.width
                <= outer.origin.x + outer.size.width + tolerance
            && inner.origin.y + inner.size.height
                <= outer.origin.y + outer.size.height + tolerance
    }
}
