import SashwireCore

/// Sends a running show's messages to Sashwire.app in order, from a task
/// of its own, so the show never waits for the app to read them.
///
/// `queue(_:)` returns at once: while the app has stopped reading, or its
/// socket is full, the show still reads the terminal, and prefix `q` still
/// quits. `stop()` drops what waits, so quitting never waits for the app,
/// which releases held keys when the session ends.
///
/// At most `pendingLimit` messages wait behind the one being sent, room
/// for the largest burst the show makes. Past it:
///
/// - a new message is dropped, unless it is the up of a key or button
///   whose down went in, which always goes: the extra is bounded by the
///   keys and buttons held. A down dropped takes its up with it.
/// - a request (`listRequest`, `appsRequest`, `launch`) and a window's
///   `show` and `hide` always go: the session waits for a request's
///   answer, and the app must know what is shown. They are few, one a
///   key press at most.
/// - a resize always goes in. A newer one takes the place of its
///   window's last waiting resize, wherever the queue stands, unless a
///   `show` or `hide` of that window waits after it. Then the newer one
///   joins the end, behind them, so it never goes ahead of them and the
///   app ends at the newer size. So one resize waits per window, plus
///   one more behind each of that window's waiting shows and hides.
///
///     queue(m) --> waiting (pendingLimit, + held ups, + requests,
///                           show and hide, + a resize per window,
///                           + one behind each of its shows and hides)
///              --> one send at a time
actor LinkSender {
    /// Most messages that wait behind the one being sent: two whole
    /// pastes, typed as a down and an up a character, with room to spare.
    static let pendingLimit = 2 * InputForwarder.maxPasteCharacters + 1024

    // Whether a task is sending what waits.
    private enum Activity {
        case idle
        case sending
    }

    // Whether messages are still taken.
    private enum Intake {
        case open
        case stopped
    }

    // A key, by its key code, or a mouse button: what goes down and up.
    private enum Pressable: Hashable {
        case key(UInt16)
        case button(MouseButton)
    }

    // A key or button going down or up. Keys without a key code are typed
    // as text, down only, so they are neither.
    private enum Edge {
        case down(Pressable)
        case up(Pressable)

        init?(_ message: Message) {
            switch message {
            case .input(.key(let key)):
                guard let keyCode = key.keyCode else {
                    return nil
                }
                self = key.phase == .down ? .down(.key(keyCode)) : .up(.key(keyCode))
            case .input(.mouse(let mouse)) where mouse.action == .down:
                self = .down(.button(mouse.button))
            case .input(.mouse(let mouse)) where mouse.action == .up:
                self = .up(.button(mouse.button))
            default:
                return nil
            }
        }
    }

    private let link: AppLink

    // Messages queued and not yet sent, oldest first.
    private var waiting: [Message] = []

    // Keys and buttons whose down went in, until their up does.
    private var admitted: Set<Pressable> = []

    // Keys and buttons whose down was dropped, until their up is.
    private var dropped: Set<Pressable> = []

    private var activity = Activity.idle
    private var intake = Intake.open

    /// A sender over `link`.
    init(_ link: AppLink) {
        self.link = link
    }

    /// How many messages wait. For tests.
    var waitingCount: Int {
        waiting.count
    }

    /// Queues `message` behind those waiting and returns; a task sends
    /// them in order. Past `pendingLimit` it goes only as the type's doc
    /// says, and nothing goes after `stop()`.
    func queue(_ message: Message) {
        guard intake == .open else {
            return
        }

        if case .resize(let size) = message, let index = replaceableResize(of: size.windowID) {
            waiting[index] = message
            return
        }
        guard Self.isResize(message) || admits(message) else {
            return
        }

        waiting.append(message)
        guard activity == .idle else {
            return
        }

        activity = .sending
        Task { await sendWaiting() }
    }

    /// Drops what waits and takes nothing more. Returns whether a send is
    /// under way or about to start, as when the app has stopped reading:
    /// anything sent now would wait behind it.
    func stop() -> Bool {
        intake = .stopped
        waiting.removeAll()
        return activity == .sending
    }

    // Whether `message`, not a resize, joins the waiting messages, noting
    // the downs that go in or are dropped. Below `pendingLimit` all do;
    // past it only the up of a down that went in, and what always goes.
    private func admits(_ message: Message) -> Bool {
        let hasRoom = waiting.count < Self.pendingLimit
        switch Edge(message) {
        case .down(let pressable)?:
            if hasRoom {
                admitted.insert(pressable)
                dropped.remove(pressable)
            } else if !admitted.contains(pressable) {
                dropped.insert(pressable)
            }
            return hasRoom
        case .up(let pressable)?:
            if admitted.remove(pressable) != nil {
                return true
            }
            if dropped.remove(pressable) != nil {
                return false
            }
            return hasRoom
        case nil:
            return hasRoom || Self.alwaysGoes(message)
        }
    }

    // Whether `message` goes past `pendingLimit`: a request, whose answer
    // the session waits for, or a window's show or hide.
    private static func alwaysGoes(_ message: Message) -> Bool {
        switch message {
        case .listRequest, .appsRequest, .launch, .show, .hide:
            true
        default:
            false
        }
    }

    // Whether `message` tells the app the pane's size.
    private static func isResize(_ message: Message) -> Bool {
        if case .resize = message {
            return true
        }

        return false
    }

    // Where window `windowID`'s resize waits, for a newer one to take its
    // place. Nil when none waits, or a show or hide of that window waits
    // after it: then the newer one joins the end.
    private func replaceableResize(of windowID: UInt32) -> Int? {
        guard let index = waiting.lastIndex(where: { Self.sizedWindow($0) == windowID }),
            Self.isResize(waiting[index])
        else {
            return nil
        }

        return index
    }

    // The window whose pane `message` sizes, shows or hides; nil for any
    // other message.
    private static func sizedWindow(_ message: Message) -> UInt32? {
        switch message {
        case .resize(let size), .show(let size):
            size.windowID
        case .hide(let windowID):
            windowID
        default:
            nil
        }
    }

    // Sends what waits, oldest first, until nothing does or the sender
    // stops.
    private func sendWaiting() async {
        while intake == .open, !waiting.isEmpty {
            await link.send(waiting.removeFirst())
        }
        activity = .idle
    }
}
