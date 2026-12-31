import SashwireCore

/// What the show does with something the terminal sent.
enum ForwardAction: Equatable {
    /// Send this input event to the app.
    case send(InputEvent)

    /// End the show: prefix `q`.
    case quit

    /// Open the window picker: prefix `w`.
    case windows

    /// Open the key help: prefix `?`.
    case help

    /// With splits on, a pane key: prefix `|`, `-`, `o`, `x` or an arrow.
    case pane(PaneCommand)

    /// `actions` with each run of adjacent scrolls for one window, at one
    /// position, with the same modifiers, summed into one scroll, clamped
    /// to `Int16`. A trackpad sends dozens of wheel reports per gesture.
    static func coalesced(_ actions: [ForwardAction]) -> [ForwardAction] {
        var merged: [ForwardAction] = []
        var sum: ScrollSum?
        for action in actions {
            if let event = action.scroll, sum?.add(event) == true {
                continue
            }
            if let sum {
                merged.append(sum.action)
            }
            sum = action.scroll.map(ScrollSum.init)
            if sum == nil {
                merged.append(action)
            }
        }
        if let sum {
            merged.append(sum.action)
        }
        return merged
    }
}

// Summing scrolls.
extension ForwardAction {
    /// The scroll this action sends, if it sends one.
    private var scroll: MouseEvent? {
        guard case .send(.mouse(let event)) = self, event.action == .scroll else {
            return nil
        }
        return event
    }

    /// A run of scrolls being summed. The sums are `Int`, so no run can
    /// overflow them; they are clamped once, when the run ends.
    private struct ScrollSum {
        private let first: MouseEvent
        private var scrollX: Int
        private var scrollY: Int

        init(_ event: MouseEvent) {
            first = event
            scrollX = Int(event.scrollX)
            scrollY = Int(event.scrollY)
        }

        /// The summed scroll.
        var action: ForwardAction {
            .send(
                .mouse(
                    MouseEvent(
                        windowID: first.windowID, x: first.x, y: first.y, button: first.button,
                        action: .scroll, scrollX: Int16(clamping: scrollX),
                        scrollY: Int16(clamping: scrollY), modifiers: first.modifiers)))
        }

        /// Adds `event` if it scrolls the same window at the same position
        /// with the same modifiers; whether it did.
        mutating func add(_ event: MouseEvent) -> Bool {
            guard event.windowID == first.windowID, event.x == first.x, event.y == first.y,
                event.modifiers == first.modifiers
            else {
                return false
            }
            scrollX += Int(event.scrollX)
            scrollY += Int(event.scrollY)
            return true
        }
    }
}

/// Turns what the terminal sends into input events for the shown window,
/// and finds prefix `q`, `w` and `?`, and the pane keys with splits on.
///
/// Keys go through the prefix (`PrefixKeys`) and `KeyTranslation`, mouse
/// reports through `PointerMapping`. It remembers which keys and buttons it
/// sent down, so it sends a release only for one of those, and focus lost
/// releases them all. Pasted text is typed as text, never read as keys or
/// the prefix, at most `maxPasteCharacters` characters a paste; a paste
/// disarms a prefix waiting for its key. Nothing here logs: passwords are
/// typed through it.
struct InputForwarder {
    /// Most characters typed from one paste.
    static let maxPasteCharacters = 4096

    private var keys: KeyForwarding
    private var mouse: MouseForwarding
    private var paste: PasteTyping

    /// A forwarder for window `windowID`, reading keys in `keyboard`'s
    /// protocol, with the pane keys acting only when `splits` is on.
    init(windowID: UInt32, keyboard: KeyboardProtocol, splits: SplitsSwitch = .off) {
        keys = KeyForwarding(windowID: windowID, keyboard: keyboard, splits: splits)
        mouse = MouseForwarding(windowID: windowID)
        paste = PasteTyping(windowID: windowID)
    }

    /// The actions for `input`, in order.
    ///
    /// `pointer` is where the shown frame is drawn now. Each call maps
    /// mouse positions with the geometry it is given, so after a resize or
    /// a new frame size the caller passes the new one. Without one (no
    /// frame drawn yet), mouse reports send nothing but the release of a
    /// button sent down, where it last was.
    mutating func forward(_ input: TerminalInput, pointer: PointerGeometry?) -> [ForwardAction] {
        switch input {
        case .key(let press):
            return keys.forward(press)
        case .mouse(let report):
            return mouse.forward(report, pointer: pointer, adding: keys.command)
        case .focus(.lost):
            return mouse.releaseAll() + keys.releaseAll()
        case .paste(let event):
            if case .started = event {
                keys.disarmPrefix()
            }
            return paste.type(event)
        case .focus(.gained), .graphicsReply, .deviceAttributes, .statusReport, .cellSize,
            .keyboardFlags, .modeReport:
            return []
        }
    }

    /// Whether a mouse button other than `button` was sent down and isn't
    /// up yet.
    func holdsButton(otherThan button: PointerButton) -> Bool {
        mouse.holds(otherThan: button)
    }
}

// Pasted text.
extension InputForwarder {
    /// Types a paste's text, a character at a time, within its budget.
    private struct PasteTyping {
        /// A CR, typed as Return.
        private static let carriageReturn: Character = "\r"

        private let windowID: UInt32

        /// Characters the open paste may still type.
        private var budget = 0

        /// A CR that ended the latest text, held until the next text shows
        /// whether an LF follows: CRLF is one Return. Only a CR is held; a
        /// character split across reads in another way (an accent apart
        /// from its letter) may type as two keys.
        private var heldReturn = ""

        init(windowID: UInt32) {
            self.windowID = windowID
        }

        /// The key events `event` types.
        mutating func type(_ event: PasteEvent) -> [ForwardAction] {
            switch event {
            case .started:
                budget = InputForwarder.maxPasteCharacters
                heldReturn = ""
                return []
            case .text(let text):
                var text = heldReturn + text
                heldReturn = ""
                if text.last == Self.carriageReturn {
                    text.removeLast()
                    heldReturn = String(Self.carriageReturn)
                }
                return typed(text)
            case .ended:
                defer { heldReturn = "" }
                return typed(heldReturn)
            }
        }

        /// `text`'s characters as keys, down and up, while the budget
        /// lasts. Every character counts, typed or not.
        private mutating func typed(_ text: String) -> [ForwardAction] {
            var actions: [ForwardAction] = []
            for character in text {
                guard budget > 0 else {
                    break
                }
                budget -= 1
                actions += KeyTranslation.pasted(character, windowID: windowID).map {
                    .send(.key($0))
                }
            }
            return actions
        }
    }
}
