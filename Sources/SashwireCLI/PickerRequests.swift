import SashwireCore

/// What the session has asked Sashwire.app that waits for an answer, by
/// request id.
///
/// Each reply carries the id of the request it answers, and an error that
/// refuses a request carries its id too (`ErrorKey.request`), so an answer
/// takes off the request its id names, in whatever order answers come; an
/// id that names none answers nothing. Nothing waits on another request:
/// while a launch waits, everything else goes out as at any other time.
///
/// One request of each kind is out at a time, whatever its id: one list
/// request, one apps request, and one launch of each app. While one of
/// its kind waits, another isn't sent, and that one's answer serves when
/// it comes: going in and out of a list asks a silent app nothing more,
/// and an app chosen again while it starts shows when its first launch
/// is answered. Such a request isn't given an id (`admits(_:)`). A
/// launch of another app goes out, and the app refuses it while one
/// starts.
///
///     sent(1, as: .list)              waiting: 1 list
///     sent(2, as: .launch(notes))     waiting: 1 list, 2 launch(notes)
///     admits(.list)  -> false         (a list request waits)
///     admits(.apps)  -> true
///     admits(.launch(notes)) -> false (Notes's launch waits)
///     admits(.launch(xcode)) -> true
///     sent(3, as: .apps)              waiting: 1 list, 2 launch(notes), 3 apps
///     answered(2)    -> launch(notes) waiting: 1 list, 3 apps
///     answered(1)    -> list          waiting: 3 apps
///     answered(9)    -> nil           (none waits as 9)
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

    /// Requests sent and not yet answered, by id.
    private var waiting: [RequestID: Kind] = [:]

    /// Whether no request waits for an answer.
    var isEmpty: Bool {
        waiting.isEmpty
    }

    /// Whether a request of `kind` was sent and waits for its answer.
    func waits(_ kind: Kind) -> Bool {
        waiting.values.contains(kind)
    }

    /// Whether a request of `kind` may go out now: only while none of its
    /// kind waits, so a launch only while none of the same bundle waits.
    /// Ask before giving a request its id, so ids count the requests that
    /// go out.
    func admits(_ kind: Kind) -> Bool {
        !waits(kind)
    }

    /// Notes request `id`, of `kind`, going to the app: it waits for its
    /// answer from then on.
    mutating func sent(_ id: RequestID, as kind: Kind) {
        waiting[id] = kind
    }

    /// Takes the request `id` names off as answered and returns its kind;
    /// nil, and nothing taken off, when none waits as `id`.
    mutating func answered(_ id: RequestID) -> Kind? {
        waiting.removeValue(forKey: id)
    }
}
