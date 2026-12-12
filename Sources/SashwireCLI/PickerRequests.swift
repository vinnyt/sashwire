import SashwireCore

/// What the session has asked Sashwire.app that waits for an answer,
/// oldest first, and what it holds back while a launch waits.
///
/// The session reads neither the request ids replies carry nor an
/// error's key: each answers the oldest request still waiting. A launch's
/// answer can't be told from what a message sent after it would get, so
/// while a launch waits nothing is sent: every message the session sends
/// meanwhile, a window's `show`, input, `resize` and `hide` as much as the
/// picker's requests, is held, and goes out once the launch is answered,
/// in the order it was sent.
///
/// A list or apps request isn't sent, or held, while one of its kind
/// waits or is held, whatever its id: that one's answer serves the list
/// up when it comes, so going in and out of a list asks a silent app
/// nothing more. Such a request isn't given an id (`admits(_:)`).
///
///     send(.listRequest(1))    -> true    waiting: list
///     send(.launch(2, notes))  -> true    waiting: list, launch(notes)
///     send(.appsRequest(3))    -> false   held: appsRequest(3)
///     send(.show(pane))        -> false   held: appsRequest(3), show(pane)
///     admits(.list)            -> false   (a list request waits)
///     answered()               -> list    waiting: launch(notes)
///     answered()               -> launch(notes),
///                                 release [appsRequest(3), show(pane)]
///                                         waiting: apps
struct PickerRequests {
    /// What a request asks for.
    enum Kind: Equatable, Sendable {
        /// The windows on screen (`listRequest`).
        case list

        /// The installed apps (`appsRequest`).
        case apps

        /// Starting the app bundle `LaunchTarget` names (`launch`).
        case launch(LaunchTarget)

        /// The request `message` makes, whatever its id; nil for a message
        /// with no answer to wait for, such as `show` or `hide`.
        init?(_ message: Message) {
            switch message {
            case .listRequest:
                self = .list
            case .appsRequest:
                self = .apps
            case .launch(_, let target):
                self = .launch(target)
            default:
                return nil
            }
        }

        /// The message that asks for it as request `id`.
        func message(_ id: RequestID) -> Message {
            switch self {
            case .list:
                .listRequest(id)
            case .apps:
                .appsRequest(id)
            case .launch(let target):
                .launch(id, target)
            }
        }

        /// Whether it starts an app.
        var isLaunch: Bool {
            guard case .launch = self else {
                return false
            }

            return true
        }
    }

    /// Requests sent and not yet answered, oldest first.
    private var waiting: [Kind] = []

    /// Messages not sent because a launch waits, oldest first.
    private var held: [Message] = []

    /// Whether no request waits for an answer. Nothing is held then.
    var isEmpty: Bool {
        waiting.isEmpty
    }

    /// Whether a launch waits for its answer, so what is sent is held.
    var holds: Bool {
        waiting.contains(where: \.isLaunch)
    }

    /// The request the app's next reply or error answers: the oldest
    /// waiting; nil when none waits.
    var oldest: Kind? {
        waiting.first
    }

    /// Whether a list request waits for its answer, or is held behind a
    /// launch: while a window is shown, the hint's ticker asks for no
    /// other, so one list request is out at a time.
    var asksForList: Bool {
        isOut(.list)
    }

    /// Whether `send(_:)` would send or hold a request of `kind`: a launch
    /// always; a list or apps request while none of its kind waits or is
    /// held. Ask before giving a request its id, so ids count the requests
    /// that go out.
    func admits(_ kind: Kind) -> Bool {
        kind.isLaunch || !isOut(kind)
    }

    /// Notes `message` going to the app. True: send it now; a request
    /// waits for its answer from then on. False: it isn't sent now. A list
    /// or apps request that `admits(_:)` refuses is dropped; anything
    /// else, while a launch waits, is held until its answer.
    mutating func send(_ message: Message) -> Bool {
        if let kind = Kind(message), !admits(kind) {
            return false
        }
        guard holds else {
            if let kind = Kind(message) {
                waiting.append(kind)
            }
            return true
        }

        held.append(message)
        return false
    }

    /// Takes the oldest waiting request off as answered and returns its
    /// kind, nil when none waits. When it was a launch, `release` is what
    /// was held, oldest first, to send now; its requests wait from then
    /// on. A launch among it holds back what came after it in turn.
    mutating func answered() -> (kind: Kind?, release: [Message]) {
        guard !waiting.isEmpty else {
            return (nil, [])
        }

        let kind = waiting.removeFirst()
        guard kind.isLaunch else {
            return (kind, [])
        }

        var release: [Message] = []
        while !held.isEmpty, !holds {
            let next = held.removeFirst()
            if let request = Kind(next) {
                waiting.append(request)
            }
            release.append(next)
        }
        return (kind, release)
    }

    // Whether a request of `kind` waits for its answer or is held. Held
    // requests are compared by kind: their ids always differ.
    private func isOut(_ kind: Kind) -> Bool {
        waiting.contains(kind) || held.contains { Kind($0) == kind }
    }
}
