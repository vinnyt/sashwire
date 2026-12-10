import SashwireCore

/// What the session has asked Sashwire.app that waits for an answer,
/// oldest first, and what it holds back while a launch waits.
///
/// Replies and errors carry no request id, so each answers the oldest
/// request still waiting. A launch's answer can't be told from what a
/// message sent after it would get, so while a launch waits nothing is
/// sent: every message the session sends meanwhile, a window's `show`,
/// input, `resize` and `hide` as much as the picker's requests, is held,
/// and goes out once the launch is answered, in the order it was sent.
///
/// A list or apps request isn't sent, or held, while one of its kind
/// waits or is held: that one's answer serves the list up when it comes,
/// so going in and out of a list asks a silent app nothing more.
///
///     send(.listRequest)    -> true    waiting: list
///     send(.launch(notes))  -> true    waiting: list, launch(notes)
///     send(.appsRequest)    -> false   held: appsRequest
///     send(.show(pane))     -> false   held: appsRequest, show(pane)
///     send(.listRequest)    -> false   (a list request waits)
///     answered()            -> list    waiting: launch(notes)
///     answered()            -> launch(notes),
///                              release [appsRequest, show(pane)]
///                                      waiting: apps
struct PickerRequests {
    /// What a request asks for.
    enum Kind: Equatable, Sendable {
        /// The windows on screen (`listRequest`).
        case list

        /// The installed apps (`appsRequest`).
        case apps

        /// Starting the app bundle `LaunchTarget` names (`launch`).
        case launch(LaunchTarget)

        /// The request `message` makes; nil for a message with no answer
        /// to wait for, such as `show` or `hide`.
        init?(_ message: Message) {
            switch message {
            case .listRequest:
                self = .list
            case .appsRequest:
                self = .apps
            case .launch(let target):
                self = .launch(target)
            default:
                return nil
            }
        }

        /// The message that asks for it.
        var message: Message {
            switch self {
            case .list:
                .listRequest
            case .apps:
                .appsRequest
            case .launch(let target):
                .launch(target)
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
        isOut(.listRequest)
    }

    /// Notes `message` going to the app. True: send it now; a request
    /// waits for its answer from then on. False: it isn't sent now. A list
    /// or apps request while one of its kind waits or is held is dropped;
    /// anything else, while a launch waits, is held until its answer.
    mutating func send(_ message: Message) -> Bool {
        if let kind = Kind(message), !kind.isLaunch, isOut(message) {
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

    // Whether the request `message` makes waits for its answer or is held.
    private func isOut(_ message: Message) -> Bool {
        guard let kind = Kind(message) else {
            return false
        }

        return waiting.contains(kind) || held.contains(message)
    }
}
