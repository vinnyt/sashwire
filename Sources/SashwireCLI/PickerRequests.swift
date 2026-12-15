import SashwireCore

/// What the session has asked Sashwire.app that waits for an answer, by
/// request id, and which pane asked.
///
/// Each reply carries the id of the request it answers, and an error that
/// refuses a request carries its id too (`ErrorKey.request`), so an answer
/// takes off the request its id names, in whatever order answers come,
/// with the pane that sent it; an id that names none answers nothing, and
/// no pane. Nothing waits on another request: while a launch waits,
/// everything else goes out as at any other time.
///
/// One list request and one apps request are out at a time, whichever
/// pane asks, and one launch of each app from each pane. While one of its
/// kind waits, another isn't sent, and that one's answer serves when it
/// comes: going in and out of a list asks a silent app nothing more, and
/// an app chosen again in a pane while it starts there shows when its
/// first launch is answered. Such a request isn't given an id
/// (`admits(_:by:)`). A launch of another app, or of the same app from
/// another pane, goes out, and the app refuses it while one starts.
///
///     sent(1, as: .list, by: 1)           waiting: 1 list
///     sent(2, as: .launch(notes), by: 1)  waiting: 1 list, 2 launch(notes)
///     admits(.list, by: 2)  -> false      (a list request waits)
///     admits(.apps, by: 2)  -> true
///     admits(.launch(notes), by: 1) -> false  (pane 1's Notes launch waits)
///     admits(.launch(notes), by: 2) -> true
///     admits(.launch(xcode), by: 1) -> true
///     sent(3, as: .apps, by: 2)           waiting: 1 list, 2 launch(notes), 3 apps
///     answer(2)    -> launch(notes), pane 1   waiting: 1 list, 3 apps
///     answer(1)    -> list, pane 1            waiting: 3 apps
///     answer(9)    -> nil                     (none waits as 9)
struct PickerRequests {
    /// What a request asks for.
    enum Kind: Equatable, Sendable {
        /// The windows on screen (`listRequest`).
        case list

        /// The installed apps (`appsRequest`).
        case apps

        /// Starting the app bundle `LaunchTarget` names (`launch`).
        case launch(LaunchTarget)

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
    }

    /// What an answer takes off: the request's kind, and the pane that
    /// sent it, which the answer is for.
    struct Answer: Equatable, Sendable {
        /// What the request asked for.
        let kind: Kind

        /// The pane that asked.
        let pane: PaneID
    }

    /// Requests sent and not yet answered, by id.
    private var waiting: [RequestID: Answer] = [:]

    /// Whether no request waits for an answer.
    var isEmpty: Bool {
        waiting.isEmpty
    }

    /// Whether a request of `kind` was sent, by any pane, and waits for
    /// its answer.
    func waits(_ kind: Kind) -> Bool {
        waiting.values.contains { $0.kind == kind }
    }

    /// Whether a request of `kind` may go out now for `pane`: a list or
    /// apps request only while none waits, whichever pane sent it; a
    /// launch only while `pane` has none of the same bundle waiting. Ask
    /// before giving a request its id, so ids count the requests that go
    /// out.
    func admits(_ kind: Kind, by pane: PaneID) -> Bool {
        guard case .launch = kind else {
            return !waits(kind)
        }

        return !waiting.values.contains(Answer(kind: kind, pane: pane))
    }

    /// Notes request `id`, of `kind`, going to the app for `pane`: it
    /// waits for its answer from then on.
    mutating func sent(_ id: RequestID, as kind: Kind, by pane: PaneID = ShowPane.firstID) {
        waiting[id] = Answer(kind: kind, pane: pane)
    }

    /// Takes the request `id` names off as answered and returns its kind
    /// and pane; nil, and nothing taken off, when none waits as `id`.
    mutating func answer(_ id: RequestID) -> Answer? {
        waiting.removeValue(forKey: id)
    }

    /// Takes the request `id` names off as answered and returns its kind
    /// (`answer(_:)`).
    mutating func answered(_ id: RequestID) -> Kind? {
        answer(id)?.kind
    }
}
