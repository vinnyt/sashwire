import SashwireCore

/// Plans the events to post for one share's wire input, remembering the
/// keys and buttons it pressed so each is released exactly once.
///
/// Keys: a down of a held key is an autorepeat; an up of a key that isn't
/// held is dropped; an up types nothing and carries its own modifiers. A
/// key with Command or Control held types no text, so an app that reads
/// text rather than key codes can't type it. A key with no key code is
/// typed as text on `textKeyCode`, down and up at once, without Command or
/// Control. Text loses its control characters
/// and is cut to whole characters within `maxTextUnits`. A text-only key
/// posted while a real A (key code 0) is held may make the system release
/// that A early; its later up from here is then redundant. A modifier
/// key's own code is dropped: modifiers travel only as each event's flags.
///
/// Mouse: a press, move or scroll is mapped only inside the frame, and a
/// press or scroll away from the pointer's last posted point is preceded
/// by a move there. A release or drag needs its button held and is
/// clamped to the frame's edge, then kept on the part of the window the
/// press was allowed on, if given, unless the injector let it go onto
/// another, or left it unmoved (`StrayLanding`): then at the pointer, at
/// its press after a drag onto another part or with a menu at the pointer
/// (`noteMenu(_:at:)`), or, pressed on a menu, under none (`noteEscape`).
/// A release with no drag since the mapping changed (`noteRemap()`) goes
/// up at the pointer, unless pressed on a menu: then it is left unmoved. A
/// press of a button already held is dropped.
struct InputState {
    /// Modifiers a text-only key is typed without, so it can't become a
    /// shortcut; a key with a key code types no text while one is held.
    private static let textDropsModifiers: Modifiers = [.command, .control]

    /// Keys down, in press order.
    private var keys: [UInt16] = []

    /// Buttons down, in press order.
    private var buttons: [HeldButton] = []

    /// The last point a pointer event was posted at; `nil` before any.
    private var pointer: Point?

    private var clicks = ClickCounter()

    /// Nothing held.
    init() {}

    /// How sure the injector must be that the window is focused before
    /// `event` is posted. A press (a key down that isn't a repeat, a
    /// button press or a scroll) waits until it is; a repeat of a held key
    /// checks once; releases, drags and moves follow their press.
    func focusCheck(for event: InputEvent) -> FocusCheck {
        switch event {
        case .key(let key):
            guard key.phase == .down else {
                return .notNeeded
            }
            // A text-only key is typed down and up at once, so never held.
            guard let keyCode = key.keyCode else {
                return .untilFocused
            }
            return keys.contains(keyCode) ? .once : .untilFocused
        case .mouse(let mouse):
            let isPress = mouse.action == .down || mouse.action == .scroll
            return isPress ? .untilFocused : .notNeeded
        }
    }

    /// The events to post for `event`, mapped with `geometry`; empty when
    /// it is dropped. `area` is the part of a window a press may land on,
    /// if known: its drags and release stay on it, unless the injector let
    /// one go elsewhere (`stray`). `now` times double and triple clicks.
    mutating func plan(
        _ event: InputEvent, geometry: ShareGeometry, area: PressPart? = nil,
        stray: StrayLanding? = nil, now: ContinuousClock.Instant
    ) -> [PostedInput] {
        switch event {
        case .key(let key):
            return planKey(key)
        case .mouse(let mouse):
            return planMouse(mouse, geometry: geometry, area: area, stray: stray, now: now)
        }
    }

    /// A drag or release of a held button that maps, with `geometry`, off
    /// the part of the window its press may land on, or a release past the
    /// picture's edge, or pressed on a menu with no drag since the mapping
    /// changed (these two with no point); nil for any other event.
    func stray(of event: InputEvent, geometry: ShareGeometry) -> StrayEvent? {
        guard case .mouse(let mouse) = event, mouse.action == .drag || mouse.action == .up,
            let held = heldIndex(of: mouse.button).map({ buttons[$0] }),
            let part = held.area, mouse.action == .drag || !held.isRemapped || held.isOnMenu,
            let point = geometry.screenPoint(Point(x: mouse.x, y: mouse.y), clamp: .toEdge),
            !part.contains(point) || (mouse.action == .up && (mouse.isPastEdge || held.isRemapped))
        else {
            return nil
        }
        let kept = mouse.action == .drag && !held.isOnMenu ? part.clamped(point) : nil
        let isBlind = mouse.isPastEdge || (mouse.action == .up && held.isRemapped)
        return StrayEvent(point: isBlind ? nil : point, kept: kept, part: part)
    }

    /// The picture's mapping changed: until its next drag, each button held
    /// goes up where the pointer last went, or beside the menu pressed on.
    mutating func noteRemap() {
        for index in buttons.indices {
            buttons[index].isRemapped = true
        }
    }

    /// Where the pointer last went, while a held button (`button`'s; any, if
    /// nil), not pressed on a menu nor away, would go up there unmoved.
    func unmovedPointer(of button: MouseButton? = nil) -> Point? {
        let isHome = buttons.contains {
            !$0.isAway && !$0.isOnMenu && (button == nil || $0.button == button)
        }
        return isHome ? pointer : nil
    }

    /// The menu a held button (`button`'s; any, if nil) was pressed on.
    func menuPress(of button: MouseButton? = nil) -> (menu: Rect, pointer: Point)? {
        let held = buttons.first { $0.isOnMenu && (button == nil || $0.button == button) }
        guard let menu = held?.area?.frame, let pointer else {
            return nil
        }
        return (menu, pointer)
    }

    /// Where buttons pressed on a menu go up unmoved; at the pointer if nil.
    mutating func noteEscape(_ point: Point?) {
        for index in buttons.indices where buttons[index].isOnMenu {
            buttons[index].escape = point
        }
    }

    /// Whether the window server found a menu at `point`, where the
    /// pointer last went. If so, or if the pointer moved since, each held
    /// button released unmoved goes up at its press, until its next drag.
    mutating func noteMenu(_ isFound: Bool, at point: Point) {
        guard isFound || pointer != point else {
            return
        }
        for index in buttons.indices {
            buttons[index].isAway = true
        }
    }

    /// Ups for every button held, then every key held, in press order;
    /// afterwards nothing is held. Each button goes up as if released
    /// unmoved, minding no mapping change: at its escape if pressed on a
    /// menu, at its press if away (`noteMenu(_:at:)`), else at the pointer.
    mutating func releaseAll() -> [PostedInput] {
        // Every press sets the pointer, so it is known while a button is
        // held; the press point is only a fallback.
        let buttonUps = buttons.map { held in
            let home = held.isOnMenu ? held.escape : held.isAway ? held.point : nil
            return Self.mouse(.up, held, at: home ?? pointer ?? held.point, flags: [])
        }
        let keyUps = keys.map { Self.keyUp($0, flags: []) }
        buttons = []
        keys = []
        return buttonUps + keyUps
    }

    // MARK: - Keys

    private mutating func planKey(_ event: KeyEvent) -> [PostedInput] {
        guard let keyCode = event.keyCode else {
            return typeText(event)
        }

        switch event.phase {
        case .down:
            return pressKey(keyCode, event)
        case .up:
            return releaseKey(keyCode, flags: event.modifiers)
        }
    }

    private mutating func pressKey(_ keyCode: UInt16, _ event: KeyEvent) -> [PostedInput] {
        guard !Self.modifierKeyCodes.contains(keyCode), !Self.isBlocked(keyCode, event.modifiers)
        else {
            return []
        }

        // The blocked check comes first, so a repeat can't post one either.
        let isHeld = keys.contains(keyCode)
        if !isHeld {
            keys.append(keyCode)
        }
        let typesText = event.modifiers.isDisjoint(with: Self.textDropsModifiers)
        let key = PostedKey(
            keyCode: keyCode, text: typesText ? Self.postedText(event.text) : "",
            flags: event.modifiers, stroke: isHeld ? .autorepeat : .down)
        return [.key(key)]
    }

    private mutating func releaseKey(_ keyCode: UInt16, flags: Modifiers) -> [PostedInput] {
        guard let index = keys.firstIndex(of: keyCode) else {
            return []
        }
        keys.remove(at: index)
        return [Self.keyUp(keyCode, flags: flags)]
    }

    /// A key with text but no key code, typed down and up at once. Its up
    /// is dropped: nothing stays held.
    private func typeText(_ event: KeyEvent) -> [PostedInput] {
        let text = Self.postedText(event.text)
        guard event.phase == .down, !text.isEmpty else {
            return []
        }

        let flags = event.modifiers.subtracting(Self.textDropsModifiers)
        let down = PostedKey(keyCode: Self.textKeyCode, text: text, flags: flags, stroke: .down)
        return [.key(down), Self.keyUp(Self.textKeyCode, flags: flags)]
    }

    private static func isBlocked(_ keyCode: UInt16, _ modifiers: Modifiers) -> Bool {
        blocked.contains { $0.keyCode == keyCode && modifiers.isSuperset(of: $0.modifiers) }
    }

    /// `text` without control characters, cut to the whole characters that
    /// fit in `maxTextUnits` UTF-16 units.
    private static func postedText(_ text: String) -> String {
        var posted = ""
        var units = 0
        for character in ControlCharacters.removed(from: text) {
            units += character.utf16.count
            guard units <= maxTextUnits else {
                break
            }
            posted.append(character)
        }
        return posted
    }

    private static func keyUp(_ keyCode: UInt16, flags: Modifiers) -> PostedInput {
        .key(PostedKey(keyCode: keyCode, text: "", flags: flags, stroke: .up))
    }

    // MARK: - Mouse

    private mutating func planMouse(
        _ event: MouseEvent, geometry: ShareGeometry, area: PressPart?,
        stray: StrayLanding?, now: ContinuousClock.Instant
    ) -> [PostedInput] {
        let pixel = Point(x: event.x, y: event.y)
        let moved = stray == .unmoved ? nil : geometry.screenPoint(pixel, clamp: .toEdge)
        switch event.action {
        case .move:
            return move(event, to: geometry.screenPoint(pixel, clamp: .inside))
        case .down:
            let point = geometry.screenPoint(pixel, clamp: .inside)
            return pressButton(event, at: point, area: area, now: now)
        case .up:
            return releaseButton(event, at: moved, allowed: stray?.area)
        case .drag:
            return drag(event, to: moved, allowed: stray?.area)
        case .scroll:
            return scroll(event, at: geometry.screenPoint(pixel, clamp: .inside))
        }
    }

    private mutating func move(_ event: MouseEvent, to point: Point?) -> [PostedInput] {
        guard let point else {
            return []
        }
        pointer = point
        return [Self.move(to: point, flags: event.modifiers)]
    }

    private mutating func pressButton(
        _ event: MouseEvent, at point: Point?, area: PressPart?, now: ContinuousClock.Instant
    ) -> [PostedInput] {
        guard event.button != .noButton, heldIndex(of: event.button) == nil, let point else {
            return []
        }

        let clickCount = clicks.count(event.button, at: point, now: now)
        let held = HeldButton(
            button: event.button, clickCount: clickCount, point: point, area: area?.frame,
            isOnMenu: area?.isMenu ?? false)
        buttons.append(held)
        let moves = moved(to: point, flags: event.modifiers)
        return moves + [Self.mouse(.down, held, at: point, flags: event.modifiers)]
    }

    /// An up that can't be mapped, or left unmoved, or with no drag since
    /// the mapping changed, is still posted, where the pointer last was, so
    /// the button never stays down; either of the first two after a drag
    /// onto another part (a menu's item), or with a menu where the pointer
    /// went (`noteMenu(_:at:)`), at the press, picking nothing, or, for a
    /// press on a menu, at its escape (`noteEscape(_:)`).
    private mutating func releaseButton(
        _ event: MouseEvent, at point: Point?, allowed: RoundedFrame?
    ) -> [PostedInput] {
        guard let index = heldIndex(of: event.button) else {
            return []
        }

        let held = buttons.remove(at: index)
        let mapped = held.isRemapped ? nil : point.map { held.kept($0, allowed: allowed) }
        let home = held.isOnMenu ? held.escape : held.isAway && !held.isRemapped ? held.point : nil
        let releasePoint = mapped ?? home ?? pointer ?? held.point
        pointer = releasePoint
        return [Self.mouse(.up, held, at: releasePoint, flags: event.modifiers)]
    }

    private mutating func drag(_ event: MouseEvent, to point: Point?, allowed: RoundedFrame?)
        -> [PostedInput]
    {
        guard let index = heldIndex(of: event.button), let point else {
            return []
        }

        let kept = buttons[index].kept(point, allowed: allowed)
        buttons[index].isRemapped = false
        let isAway = allowed.map { $0 != buttons[index].area && $0.contains(kept) }
        buttons[index].isAway = isAway ?? false
        pointer = kept
        return [Self.mouse(.drag, buttons[index], at: kept, flags: event.modifiers)]
    }

    private mutating func scroll(_ event: MouseEvent, at point: Point?) -> [PostedInput] {
        guard let point else {
            return []
        }

        let scroll = PostedScroll(
            point: point, deltaX: Int32(event.scrollX), deltaY: Int32(event.scrollY),
            flags: event.modifiers)
        return moved(to: point, flags: event.modifiers) + [.scroll(scroll)]
    }

    /// A move to `point` unless the pointer was last posted there.
    private mutating func moved(to point: Point, flags: Modifiers) -> [PostedInput] {
        guard pointer != point else {
            return []
        }
        pointer = point
        return [Self.move(to: point, flags: flags)]
    }

    private func heldIndex(of button: MouseButton) -> Int? {
        buttons.firstIndex { $0.button == button }
    }

    private static func move(to point: Point, flags: Modifiers) -> PostedInput {
        .mouse(
            PostedMouse(action: .move, button: .noButton, point: point, flags: flags, clickCount: 0)
        )
    }

    private static func mouse(
        _ action: PostedMouseAction, _ held: HeldButton, at point: Point, flags: Modifiers
    ) -> PostedInput {
        .mouse(
            PostedMouse(
                action: action, button: held.button, point: point, flags: flags,
                clickCount: held.clickCount))
    }
}

extension InputState {
    /// A button pressed and not yet released.
    private struct HeldButton {
        let button: MouseButton

        /// The press's click count, carried by its drags and release.
        let clickCount: Int

        /// Where it was pressed, in global points.
        let point: Point

        /// The part of the window it was pressed on, which its drags and
        /// release stay on; nil to keep them anywhere on the frame.
        let area: RoundedFrame?

        /// Whether `area` is one of the app's menus, whose item it picks.
        let isOnMenu: Bool

        /// Whether the mapping changed since its press or last drag.
        var isRemapped = false

        /// Whether its last drag went onto another part, such as a menu,
        /// or a menu was found where the pointer last went.
        var isAway = false

        /// Where it goes up unmoved, under no menu, if found (`MenuEscape`).
        var escape: Point?

        /// `point` kept on `area`, if given, unless it lies on `allowed`.
        func kept(_ point: Point, allowed: RoundedFrame?) -> Point {
            if let allowed, allowed.contains(point) {
                return point
            }
            return area?.clamped(point) ?? point
        }
    }
}
