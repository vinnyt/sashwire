import SashwireCore

/// Injects one share's wire input into its window.
///
/// A button press or scroll that maps to no point (`ShareGeometry`), such
/// as one on the backdrop of an Open or Save panel, is dropped first, with
/// no focus check, so nothing on the Mac moves.
/// A press (key down, button down, scroll) is posted only once the window,
/// or the panel or sheet shown with it, is confirmed focused. If it isn't
/// focused, the window is raised and checked again every
/// `focusInterval`, `focusChecks` times; a window never found focused
/// drops the press. A confirmed button press or scroll then asks the
/// window server which window it would land on, and Accessibility what
/// lies there only when that is another window of the app, then the
/// window server again, which must give the same window; it is posted
/// only where that may take it (`FocusReport.pressArea`), and dropped
/// anywhere else, since another window or app would take it. The
/// button's drags and release stay on the window it was pressed on,
/// except where `stray(of:by:)` lets one go (`StrayLanding`); a release
/// with no drag since the mapping changed goes up where the pointer last
/// went (`noteFrame`).
/// When the first check finds the panel or sheet focused in an app that
/// isn't frontmost (`.panelBehind`), the raise only makes the app
/// frontmost: raising the window would cover the panel. The whole wait,
/// the hit test included, is bounded by `focusBudget` on the injected
/// clock, counted from the first check: a step or hit test that ends past
/// it drops the press, even one that found the window focused, so a press
/// is never posted past it. Each step and hit read can still run past it
/// before the drop: the hit test waits for the main actor, and each
/// Accessibility message up to `messagingTimeout`. A repeat of a
/// held key gets one check, with no raise and no wait: if the window isn't
/// focused the repeat is dropped and the key stays held, so its up still
/// posts. Releases, drags and moves follow their press without a check.
///
/// ```
/// click or scroll mapping nowhere ─────▶ drop
/// check ─ focused ─────────────────────▶ plan and post
///   │ not                                 (a click or scroll: hit-test
///   │                                      it; on no window that may
///   │                                      take it: drop)
/// raise ─ failed ──────────────────────▶ drop
///   │ raised      (after panelBehind: activate, the app only)
/// (pause 20 ms, check) × 10 ─ focused ─▶ plan and post
///   │ never focused, or a pause fails ─▶ drop
/// any step or hit ending past 300 ms ──▶ drop
///
/// repeat: check ─ focused ─▶ post; not ─▶ drop (the key stays held)
/// ```
///
/// With control of only chosen apps (`InputRouter`), a move is hit-tested
/// as a click is, and a press for an Open or Save panel is dropped.
///
/// `raise()`, for the CLI's `raise`, takes a press's steps within the
/// same budget, and posts nothing.
///
/// `stop()` releases every key and button held, once; from then on all
/// input is dropped. `releaseHeld()` releases them and goes on taking
/// input; both may first ask the window server, waiting for the main
/// actor. A press waiting for focus when the injector stops is dropped
/// when its wait step ends, and takes no further step; any event whose
/// landing is being decided then is dropped when the decision ends. Callers
/// inject one event at a time, awaiting each, so events keep their order.
actor InputInjector {
    /// Where a button press or scroll, or a move that names its window, maps.
    private enum PressPoint: Equatable {
        /// The event is none of these.
        case notAPress

        /// It maps to this global point.
        case mapped(Point)

        /// It maps to no point.
        case nowhere
    }

    /// Where an event may land.
    private enum Landing {
        /// Anywhere: it isn't a button press or scroll.
        case anywhere

        /// Only on this part of a window.
        case onto(PressPart)

        /// Nowhere: drop it, for this reason.
        case refused(DropReason)
    }

    /// What a focus step found.
    private enum StepOutcome {
        /// The window is focused: post.
        case focused

        /// Not yet: take the next step.
        case pending

        /// The raise or a pause failed: drop.
        case failed
    }

    private let target: FocusTarget
    private let dependencies: InputDependencies
    private var router: InputRouter
    private var geometry: ShareGeometry
    private var inputState = InputState()
    private var isStopped = false

    /// Whether the next refusal is reported: set at start and by every
    /// post, cleared by `shouldReport()`.
    private var isReportArmed = true

    /// What the last focus check found: a raise follows a check, and
    /// raises only the app when that found `.panelBehind`; a click or
    /// scroll lands on the panel or sheet it found.
    private var lastFocus = FocusReport.unchecked

    /// An injector for `target`, mapping pointer events with `geometry`,
    /// that sends input as `permissions` allow at each event.
    init(
        target: FocusTarget, geometry: ShareGeometry, dependencies: InputDependencies,
        permissions: any PermissionReading
    ) {
        self.target = target
        self.geometry = geometry
        self.dependencies = dependencies
        router = InputRouter(
            pid: target.pid, poster: dependencies.poster, permissions: permissions)
    }

    /// Records a picture about to be sent: its size, and the capture
    /// configuration it shows, if not the share's first. Input is mapped
    /// onto it from now on: the terminal shows the pictures it is sent, in
    /// order, so a configuration is followed only once its first picture
    /// goes. A button held as the mapping changes goes up where the pointer
    /// last went, unless dragged first (`InputState.noteRemap()`).
    func noteFrame(width: Int, height: Int, config: CaptureConfig? = nil) {
        let before = geometry
        if let config {
            geometry.reconfigure(config)
        }
        geometry.noteFrame(width: width, height: height)
        if geometry != before {
            inputState.noteRemap()
        }
    }

    /// Posts `event`'s input, once the window is focused if it is a press.
    func inject(_ event: InputEvent) async -> InjectionResult {
        guard !isStopped else {
            return .dropped(.stopped)
        }

        guard pressPoint(of: event) != .nowhere else {
            return .dropped(.outsideWindow)
        }

        let deadline = dependencies.clock.now() + Self.focusBudget
        let steps = inputState.focusCheck(for: event).steps
        if !steps.isEmpty, let reason = await focusRefusal(taking: steps, by: deadline) {
            return .dropped(reason)
        }
        guard steps.isEmpty || router.canReach(lastFocus) else {
            return .dropped(.systemPanel)
        }

        let area: PressPart?
        var stray: StrayLanding?
        switch await landing(of: event) {
        case .anywhere:
            area = nil
            stray = await self.stray(of: event, by: deadline)
        case .onto(let found):
            guard dependencies.clock.now() <= deadline else {
                return .dropped(.unfocused)
            }
            area = found
        case .refused(let reason):
            return .dropped(reason)
        }

        // `stop()` may have run meanwhile, releasing what is held itself.
        guard !isStopped else {
            return .dropped(.stopped)
        }

        let inputs = inputState.plan(
            event, geometry: geometry, area: area, stray: stray, now: dependencies.clock.now())
        guard !inputs.isEmpty else {
            return .dropped(.nothingToPost)
        }

        router.post(inputs, onto: area?.window)
        isReportArmed = true
        return .posted
    }

    /// Raises the window and confirms it focused, taking a press's focus
    /// steps within `focusBudget`, and posts nothing: nil once it is
    /// focused, otherwise why not. Reporting stays as it is.
    func raise() async -> DropReason? {
        guard !isStopped else {
            return .stopped
        }

        let deadline = dependencies.clock.now() + Self.focusBudget
        return await focusRefusal(taking: FocusCheck.untilFocused.steps, by: deadline)
    }

    /// Releases everything held, then drops all later input. Stopping
    /// again does nothing.
    func stop() async {
        guard !isStopped else {
            return
        }

        isStopped = true
        await releaseHeld()
    }

    /// Releases every key and button held, and goes on taking input.
    /// Refused events can't release what they would have, so the session
    /// calls this when it refuses input. Reporting stays as it is. A
    /// button goes up as if released unmoved, so it picks no menu item
    /// (`InputState.releaseAll()`).
    func releaseHeld() async {
        await prepareRelease()
        let releases = inputState.releaseAll()
        guard !releases.isEmpty else {
            return
        }
        router.post(releases)
    }

    /// Whether to report a refusal now: true once, then false until input
    /// is posted again, so a run of refusals is reported once.
    func shouldReport() -> Bool {
        defer { isReportArmed = false }
        return isReportArmed
    }

    /// Where `event` may land, mapped as the picture is now: a button
    /// press or scroll only where the window the window server finds there
    /// may take it, as the last check found the panel or sheet; anything
    /// else anywhere. One that maps to no point, the picture having
    /// changed while it waited for focus, is left to `InputState`, which
    /// drops it; one whose point changes while the hit is read is dropped,
    /// as is one whose window changes while Accessibility is asked (a
    /// popover closing, a window coming up).
    private func landing(of event: InputEvent) async -> Landing {
        guard case .mapped(let point) = pressPoint(of: event) else {
            return .anywhere
        }

        let area = await pressArea(at: point)
        guard !isStopped else {
            return .refused(.stopped)
        }

        guard pressPoint(of: event) == .mapped(point), let area else {
            return .refused(.outsideWindow)
        }
        return .onto(area)
    }

    /// Where a press at `point` may land (`FocusReport.pressArea`): on
    /// the window the window server finds there, asking Accessibility what
    /// lies there only when that is another window of the app, then the
    /// window server again, which must give the same window.
    private func pressArea(at point: Point) async -> PressPart? {
        let focus = dependencies.focus
        let target = target
        let hit = WindowHit(point: point, window: await focus.window(at: point))
        let area = await lastFocus.pressArea(
            of: hit, showing: geometry.content, leftOut: geometry.leftOut, target: target
        ) {
            let found = await focus.element(at: point, of: target)
            let again = await focus.window(at: point)
            return again?.windowID == hit.window?.windowID ? found : nil
        }
        guard let area, let window = hit.window else {
            return nil
        }
        return PressPart(frame: area, isMenu: window.isMenu(of: target.pid), window: window)
    }

    /// Where a drag or release off its press's part goes: onto where a
    /// press may land now, such as a menu the press opened; a drag nothing
    /// may take, kept on its press's part where a press would land on that
    /// part. Else unmoved, as when its point moves, its decision ends past
    /// `deadline`, or the injector releases it meanwhile; a release so
    /// left first finds where it goes up (`prepareRelease(of:)`). One past
    /// the picture's edge goes onto nothing. Nil for any other event.
    private func stray(of event: InputEvent, by deadline: ContinuousClock.Instant) async
        -> StrayLanding?
    {
        guard let stray = inputState.stray(of: event, geometry: geometry) else {
            return nil
        }

        var area: RoundedFrame?
        if let point = stray.point {
            area = await pressArea(at: point)?.frame
        }
        var landing = area.map(StrayLanding.onto) ?? .unmoved
        if area == nil, let kept = stray.kept, await pressArea(at: kept)?.frame == stray.part {
            landing = .kept
        }
        let isCurrent =
            dependencies.clock.now() <= deadline
            && inputState.stray(of: event, geometry: geometry) == stray
        guard isCurrent, landing != .unmoved else {
            if case .mouse(let mouse) = event, mouse.action == .up {
                await prepareRelease(of: mouse.button)
            }
            return .unmoved
        }
        return landing
    }

    /// Before an unmoved release of `button` (each held, if nil): finds
    /// where one pressed on a menu goes up (`MenuEscape`), or whether one
    /// of the app's menus lies where the pointer went (`noteMenu`).
    private func prepareRelease(of button: MouseButton? = nil) async {
        let focus = dependencies.focus
        if let press = inputState.menuPress(of: button) {
            inputState.noteEscape(
                await MenuEscape.point(
                    around: press.menu, from: press.pointer, for: target, with: lastFocus,
                    using: focus))
        }
        if let pointer = inputState.unmovedPointer(of: button) {
            let window = await focus.window(at: pointer)
            inputState.noteMenu(window?.isMenu(of: target.pid) ?? false, at: pointer)
        }
    }

    /// Where a button press or scroll maps to, or a move that names its
    /// window; `.notAPress` for any other event.
    private func pressPoint(of event: InputEvent) -> PressPoint {
        guard case .mouse(let mouse) = event,
            mouse.action == .down || mouse.action == .scroll
                || (mouse.action == .move && router.isDirect)
        else {
            return .notAPress
        }

        let point = geometry.screenPoint(Point(x: mouse.x, y: mouse.y), clamp: .inside)
        return point.map(PressPoint.mapped) ?? .nowhere
    }

    /// `nil` once `steps` confirm the window focused by `deadline`;
    /// otherwise why the event is dropped. `isStopped` and the deadline
    /// are checked after every step, since `stop()` can run, and time
    /// passes, while a step waits.
    private func focusRefusal(
        taking steps: [FocusStep], by deadline: ContinuousClock.Instant
    ) async -> DropReason? {
        for step in steps {
            let outcome = await take(step)
            guard !isStopped else {
                return .stopped
            }

            guard dependencies.clock.now() <= deadline else {
                return .unfocused
            }

            switch outcome {
            case .focused:
                return nil
            case .failed:
                return .unfocused
            case .pending:
                continue
            }
        }
        return .unfocused
    }

    private func take(_ step: FocusStep) async -> StepOutcome {
        switch step {
        case .check:
            lastFocus = await dependencies.focus.state(of: target)
            return lastFocus.state == .focused ? .focused : .pending
        case .raise where lastFocus.state == .panelBehind:
            let activate = await dependencies.focus.activate(target)
            return activate == .succeeded ? .pending : .failed
        case .raise:
            let raise = await dependencies.focus.raise(target)
            return raise == .raised ? .pending : .failed
        case .pause:
            do {
                try await dependencies.sleeper.sleep(for: Self.focusInterval)
                return .pending
            } catch {
                // Cancelled or failed: focus can't be confirmed in time.
                return .failed
            }
        }
    }
}
