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
    /// The app's open menus among its windows at `snapshot` (`OpenMenus`),
    /// on the window's display, that reach past the window and its sheets,
    /// or past the panel, widen the crop to cover them too, the window's
    /// picture as a sheet does.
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
        let open = onDisplay(OpenMenus.frames(in: snapshot.appWindows), of: snapshot)
        let shown = sheets + reaching(open, past: [snapshot.frame] + sheets)
        guard
            let placed = CaptureGeometry.configuration(
                window: snapshot.frame, displays: snapshot.displays, pane: pane,
                including: shown),
            placed.displayID == current.displayID
        else {
            return .leftDisplay
        }

        let next =
            shownAlone(panel, over: snapshot, pane: pane, menus: open)
            ?? placed.filtered(.app(excluding: hidden(snapshot, showing: shown)))
        return next == current ? .unchanged : .reconfigure(next)
    }

    // `menus` on the display showing most of the window at `snapshot`.
    private static func onDisplay(_ menus: [Rect], of snapshot: WindowSnapshot) -> [Rect] {
        let displayID = CaptureGeometry.displayID(
            showingMost: snapshot.frame, among: snapshot.displays)
        return menus.filter { menu in
            CaptureGeometry.displayID(showingMost: menu, among: snapshot.displays) == displayID
        }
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
    // panel's, the crop covering the panel and those of `menus` reaching
    // past it. Its windows are found among the app's by number, or by
    // frame where Accessibility gave none (`PanelMatch.contains`). Nil for
    // a sheet, for no panel, and for a panel the capture doesn't list or
    // can't place.
    private static func shownAlone(
        _ panel: PanelMatch?, over snapshot: WindowSnapshot, pane: PixelSize, menus: [Rect]
    ) -> CaptureConfig? {
        guard let panel, panel.kind == .panel else {
            return nil
        }

        let own = snapshot.appWindows.filter { panel.contains($0.windowID, at: $0.frame) }
        guard panel.isEachListed(in: own.map { ($0.windowID, $0.frame) }) else {
            return nil
        }

        let others = snapshot.appWindows.filter { window in
            window.layer < WindowLevel.menu && !own.contains(window)
        }
        let config = CaptureGeometry.panelConfiguration(
            panel: panel.frames + reaching(menus, past: panel.frames), over: snapshot.frame,
            displays: snapshot.displays, pane: pane)
        return config?.filtered(.app(excluding: others.map(\.windowID).sorted()))
    }

    // The numbers, lowest first, of the app's windows below the menu level
    // that reach outside the window at `snapshot` and `shown`; none when
    // nothing is shown with it.
    private static func hidden(_ snapshot: WindowSnapshot, showing shown: [Rect]) -> [UInt32] {
        guard !shown.isEmpty else {
            return []
        }

        let kept = [snapshot.frame] + shown
        return snapshot.appWindows.filter { window in
            window.layer < WindowLevel.menu && !kept.contains { within(window.frame, $0) }
        }
        .map(\.windowID).sorted()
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

/// Follows a shared window while it is captured: a display capture
/// filtered to an app doesn't stop when the window closes or moves.
public struct CaptureTracker: Sendable {
    /// How often the window is read.
    public static let interval: Duration = .seconds(1)

    private let windowID: UInt32
    private let reader: any WindowFrameReading
    private let sleeper: any PollSleeper

    /// A tracker of window `windowID` that reads it with `reader` and
    /// waits with `sleeper`.
    public init(windowID: UInt32, reader: any WindowFrameReading, sleeper: any PollSleeper) {
        self.windowID = windowID
        self.reader = reader
        self.sleeper = sleeper
    }

    /// Tracks the window, captured as `config`, until its capture ends or
    /// the task is cancelled. The tracker alone reconfigures the capture,
    /// so it always knows how the window is captured.
    ///
    /// Every `interval`, or at once when `wakes` is signalled (as after a
    /// resize), it reads the window, the panel or sheet shown with it
    /// (`panel`, read only while the window is there) and the pane, then
    /// acts on `CaptureTracking.action`: a panel or sheet joins the
    /// picture up to an `interval` late, and leaves it as late. A new
    /// configuration goes to `apply`; a closed window ends `sink` with
    /// `.windowClosed`, one on another display with `.leftDisplay`, and a
    /// read or a wait that fails with `.failed`. Cancelling, even during a
    /// read or an apply, returns without applying anything more or ending
    /// `sink`: the session that cancelled stops capture itself.
    public func run(
        from config: CaptureConfig,
        pane: @escaping @Sendable () async -> PixelSize,
        panel: @escaping @Sendable () async -> PanelMatch? = { nil },
        apply: @escaping @Sendable (CaptureConfig) async -> Void,
        sink: FrameSink,
        wakes: TrackerWakeup = TrackerWakeup()
    ) async {
        var current = config
        while true {
            switch await tick(current, pane: pane, panel: panel, wakes: wakes) {
            case .cancelled:
                return
            case .failed:
                sink.end(.failed)
                return
            case .act(.unchanged):
                continue
            case .act(.reconfigure(let next)):
                await apply(next)
                current = next
                guard !Task.isCancelled else {
                    return
                }
            case .act(.closed):
                sink.end(.windowClosed)
                return
            case .act(.leftDisplay):
                sink.end(.leftDisplay)
                return
            }
        }
    }

    // How waiting for the next read ended.
    private enum Wait {
        // Time to read: `interval` passed, or a wake came.
        case due

        // The task was cancelled.
        case cancelled

        // The sleep failed.
        case failed
    }

    // What one tick found.
    private enum Tick {
        // The task was cancelled: return quietly.
        case cancelled

        // Waiting or reading failed.
        case failed

        // The window was read: act on this.
        case act(TrackingAction)
    }

    // Waits for the next read, then reads the window, the panel or sheet
    // shown with it and the pane. Cancellation is checked after the reads,
    // so a session that stopped capture meanwhile gets no apply and no
    // end.
    private func tick(
        _ current: CaptureConfig, pane: @Sendable () async -> PixelSize,
        panel: @Sendable () async -> PanelMatch?, wakes: TrackerWakeup
    ) async -> Tick {
        switch await nextRead(wakes) {
        case .due:
            break
        case .cancelled:
            return .cancelled
        case .failed:
            return .failed
        }

        let snapshot: WindowSnapshot?
        do {
            snapshot = try await reader.snapshot(windowID: windowID)
        } catch {
            return Task.isCancelled ? .cancelled : .failed
        }

        // None, and no read, once the window is gone.
        let shown = snapshot == nil ? nil : await panel()
        let paneSize = await pane()
        guard !Task.isCancelled else {
            return .cancelled
        }

        return .act(
            CaptureTracking.action(
                current: current, snapshot: snapshot, pane: paneSize, panel: shown))
    }

    // Waits `interval` or until `wakes` is signalled, whichever comes
    // first; the other wait is then cancelled. A signal taken as the sleep
    // ended is harmless: the read that follows sees what it signalled.
    private func nextRead(_ wakes: TrackerWakeup) async -> Wait {
        await withTaskGroup(of: Wait.self) { group in
            group.addTask { await sleep() }
            group.addTask {
                await wakes.wait()
                return Task.isCancelled ? .cancelled : .due
            }
            let first = await group.next() ?? .cancelled
            group.cancelAll()
            return first
        }
    }

    private func sleep() async -> Wait {
        do {
            try await sleeper.sleep(for: Self.interval)
            return .due
        } catch is CancellationError {
            return .cancelled
        } catch {
            return .failed
        }
    }
}
