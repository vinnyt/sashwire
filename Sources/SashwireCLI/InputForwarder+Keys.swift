import SashwireCore

// Keys: the prefix and key phases.
extension InputForwarder {
    /// The forwarder's keys. It sends a key down and, for a key the
    /// terminal reports the release of (Kitty mode), its up on that
    /// release; a tap, and every key in legacy mode, which never reports
    /// one, goes down and up at once.
    struct KeyForwarding {
        private let windowID: UInt32
        private let keyboard: KeyboardProtocol
        private var prefix: PrefixKeys

        /// Keys sent down and not yet up, in the order they went down, as
        /// they were pressed.
        private var held: [KeyPress] = []

        /// The modifiers the latest Kitty key event reported held. Taps,
        /// keybinds' included, change nothing: their modifiers aren't the
        /// keyboard's. `0x01` may come from a person's own Ghostty binding
        /// on a key without Cmd, and Ghostty's real Cmd-Left already
        /// reports super's press.
        private var modifiers: KeyModifiers = []

        init(windowID: UInt32, keyboard: KeyboardProtocol, splits: SplitsSwitch) {
            self.windowID = windowID
            self.keyboard = keyboard
            prefix = PrefixKeys(keyboard: keyboard, splits: splits)
        }

        /// Command while super is held, for mouse events: SGR reports have
        /// no super bit.
        var command: Modifiers {
            modifiers.contains(.superKey) ? .command : []
        }

        /// The actions for `press`.
        mutating func forward(_ press: KeyPress) -> [ForwardAction] {
            guard let press = KittyTaps.admitted(press, keyboard: keyboard) else {
                return []
            }

            if keyboard == .kitty, press.action != .tap {
                modifiers = press.modifiers
            }
            if case .modifier = press.key {
                return []
            }
            if press.action == .release {
                return release(press)
            }
            return decided(press)
        }

        /// Forgets a prefix waiting for its key, as a paste does: pasted
        /// text never reaches it, so the key after the paste would take its
        /// Command.
        mutating func disarmPrefix() {
            prefix.disarm()
        }

        /// Ups for every key sent down and not yet up, in the order they
        /// went down; forgets the modifiers held and disarms the prefix.
        mutating func releaseAll() -> [ForwardAction] {
            let ups = held.flatMap { sent($0, .up) }
            held.removeAll()
            modifiers = []
            prefix.disarm()
            return ups
        }

        /// What the prefix makes of a press, tap or repeat.
        private mutating func decided(_ press: KeyPress) -> [ForwardAction] {
            switch prefix.decide(press) {
            case .pass:
                return passed(press)
            case .swallow:
                return []
            case .quit:
                return [.quit]
            case .windows:
                return [.windows]
            case .help:
                return [.help]
            case .pane(let command):
                return [.pane(command)]
            case .sendPrefix:
                return tapped(PrefixKeys.prefix)
            case .sendWithCommand:
                return tapped(press, adding: .command)
            }
        }

        /// A key the prefix passed: down and up at once for a tap and for
        /// any key in legacy mode; else down, held until its release. A
        /// repeat is another down, only of a key held: a key the prefix
        /// took (sent with Command, swallowed, or Ctrl-] itself) isn't
        /// typed as it repeats.
        private mutating func passed(_ press: KeyPress) -> [ForwardAction] {
            if keyboard == .legacy || press.action == .tap {
                return tapped(press)
            }

            let isHeld = held.contains { $0.key == press.key }
            if press.action == .repeated, !isHeld {
                return []
            }

            let down = sent(press, .down)
            if !down.isEmpty, !isHeld {
                held.append(press)
            }
            return down
        }

        /// The up for a key sent down and not yet up; nothing for any
        /// other. The key is forgotten even when its up is nothing to send:
        /// a key typed as text has no key code to send up.
        private mutating func release(_ press: KeyPress) -> [ForwardAction] {
            guard let index = held.firstIndex(where: { $0.key == press.key }) else {
                return []
            }
            held.remove(at: index)
            return sent(press, .up)
        }

        /// `press` down then up, with `extra` held too.
        private func tapped(_ press: KeyPress, adding extra: Modifiers = []) -> [ForwardAction] {
            sent(press, .down, adding: extra) + sent(press, .up, adding: extra)
        }

        /// `press` as a key event of `phase`, if it is one to send.
        private func sent(
            _ press: KeyPress, _ phase: KeyPhase, adding extra: Modifiers = []
        ) -> [ForwardAction] {
            guard
                let event = KeyTranslation.event(
                    press, phase: phase, windowID: windowID, adding: extra)
            else {
                return []
            }
            return [.send(.key(event))]
        }
    }
}
