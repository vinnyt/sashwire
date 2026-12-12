import SashwireCore

/// What the session has asked Sashwire.app that waits for an answer, by
/// request id, and what it holds back while a launch waits.
///
/// Each reply carries the id of the request it answers, and an error that
/// refuses a request carries its id too (`ErrorKey.request`), so an answer
/// takes off the request its id names, in whatever order answers come; an
/// id that names none answers nothing. While a launch waits nothing is
/// sent: every message the session sends meanwhile, a window's `show`,
/// input, `resize` and `hide` as much as the picker's requests, is held,
/// and goes out once the launch is answered, in the order it was sent.
///
/// A list or apps request isn't sent, or held, while one of its kind
/// waits or is held, whatever its id: that one's answer serves the list
/// up when it comes, so going in and out of a list asks a silent app
/// nothing more. Such a request isn't given an id (`admits(_:)`).
///
///     send(.listRequest(1))    -> true    waiting: 1 list
///     send(.launch(2, notes))  -> true    waiting: 1 list, 2 launch(notes)
///     send(.appsRequest(3))    -> false   held: appsRequest(3)
///     send(.show(pane))        -> false   held: appsRequest(3), show(pane)
///     admits(.list)            -> false   (a list request waits)
///     answered(2)              -> launch(notes),
///                                 release [appsRequest(3), show(pane)]
///                                         waiting: 1 list, 3 apps
///     answered(1)              -> list    waiting: 3 apps
///     answered(9)              -> nil     (none waits as 9)
struct PickerRequests {
    /// What a request asks for.
    enum Kind: Equatable, Sendable {
        /// The windows on screen (`listRequest`).
        case list

        /// The installed apps (`appsRequest`).
        case apps

        /// Starting the app bundle `LaunchTarget` names (`launch`).
        case launch(LaunchTarget)

        /// The request `message` makes and its id; nil for a message with
        /// no answer to wait for, such as `show` or `hide`.
        static func request(in message: Message) -> (id: RequestID, kind: Kind)? {
            switch message {
            case .listRequest(let id):
                (id, .list)
            case .appsRequest(let id):
                (id, .apps)
            case .launch(let id, let target):
                (id, .launch(target))
            default:
                nil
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

    /// Requests sent and not yet answered, by id.
    private var waiting: [RequestID: Kind] = [:]

    /// Messages not sent because a launch waits, oldest first.
    private var held: [Message] = []

    /// Whether no request waits for an answer. Nothing is held then.
    var isEmpty: Bool {
        waiting.isEmpty
    }

    /// Whether a launch waits for its answer, so what is sent is held.
    var holds: Bool {
        waiting.values.contains(where: \.isLaunch)
    }

    /// Whether a list request waits for its answer, or is held behind a
    /// launch: while a window is shown, the hint's ticker asks for no
    /// other, so one list request is out at a time.
    var asksForList: Bool {
        isOut(.list)
    }

    /// Whether a request of `kind` was sent and waits for its answer. One
    /// held behind a launch doesn't wait yet.
    func waits(_ kind: Kind) -> Bool {
        waiting.values.contains(kind)
    }

    /// Whether `send(_:)` would send or hold a request of `kind`: a launch
    /// always; a list or apps request while none of its kind waits or is
    /// held. Ask before giving a request its id, so ids count the requests
    /// that go out.
    func admits(_ kind: Kind) -> Bool {
        kind.isLaunch || !isOut(kind)
    }

    /// Notes `message` going to the app. True: send it now; a request
    /// waits for its answer, by its id, from then on. False: it isn't sent
    /// now. A list or apps request that `admits(_:)` refuses is dropped;
    /// anything else, while a launch waits, is held until its answer.
    mutating func send(_ message: Message) -> Bool {
        let request = Kind.request(in: message)
        if let request, !admits(request.kind) {
            return false
        }
        guard holds else {
            if let request {
                waiting[request.id] = request.kind
            }
            return true
        }

        held.append(message)
        return false
    }

    /// Takes the request `id` names off as answered and returns its kind;
    /// nil, and nothing taken off, when none waits as `id`. When it was a
    /// launch, `release` is what was held, oldest first, to send now; its
    /// requests wait from then on. A launch among it holds back what came
    /// after it in turn.
    mutating func answered(_ id: RequestID) -> (kind: Kind?, release: [Message]) {
        guard let kind = waiting.removeValue(forKey: id) else {
            return (nil, [])
        }
        guard kind.isLaunch else {
            return (kind, [])
        }

        var release: [Message] = []
        while !held.isEmpty, !holds {
            let next = held.removeFirst()
            if let request = Kind.request(in: next) {
                waiting[request.id] = request.kind
            }
            release.append(next)
        }
        return (kind, release)
    }

    // Whether a request of `kind` waits for its answer or is held. Held
    // requests are compared by kind: their ids always differ.
    private func isOut(_ kind: Kind) -> Bool {
        waits(kind) || held.contains { Kind.request(in: $0)?.kind == kind }
    }
}
