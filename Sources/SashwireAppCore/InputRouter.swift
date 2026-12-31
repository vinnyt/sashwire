import SashwireCore

/// Sends one share's planned input to its app the way macOS allows now.
///
/// With control of every app it goes through the Mac's input stream. With
/// control of only chosen apps macOS refuses that, and it goes straight to
/// the app, where each pointer event names its window: the one a press,
/// move or scroll lands on, and for a drag or release the one its button
/// was pressed on, as macOS does for a real mouse. Access can change at
/// any time, so it is read at each event.
struct InputRouter {
    private let pid: Int32
    private let poster: any InputPosting
    private let permissions: any PermissionReading

    /// The window each held button was pressed on.
    private var pressed: [MouseButton: ScreenWindow] = [:]

    /// A router to the app with process ID `pid`.
    init(pid: Int32, poster: any InputPosting, permissions: any PermissionReading) {
        self.pid = pid
        self.poster = poster
        self.permissions = permissions
    }

    /// Whether input goes straight to the app now, so a move needs the
    /// window it lands on.
    var isDirect: Bool {
        permissions.reach() == .chosenApps
    }

    /// Whether the window `report` found focused can take input now: an
    /// Open or Save panel can't while input goes straight to the app.
    func canReach(_ report: FocusReport) -> Bool {
        !isDirect || report.match?.host != .panelService
    }

    /// Posts `inputs`, planned for one event or as releases. `window` is
    /// the one a press, move or scroll lands on.
    mutating func post(_ inputs: [PostedInput], onto window: ScreenWindow? = nil) {
        let windows = inputs.map { named(by: $0, onto: window) }
        guard isDirect else {
            poster.post(inputs, by: .stream)
            return
        }

        for (input, window) in zip(inputs, windows) {
            poster.post([input], by: .app(pid: pid, window: window))
        }
    }

    // The window `input` is for, noting where each button goes down; nil
    // for a key.
    private mutating func named(by input: PostedInput, onto window: ScreenWindow?)
        -> ScreenWindow?
    {
        switch input {
        case .key:
            return nil
        case .scroll:
            return window
        case .mouse(let mouse):
            switch mouse.action {
            case .move:
                return window
            case .down:
                pressed[mouse.button] = window
                return window
            case .drag:
                return pressed[mouse.button]
            case .up:
                return pressed.removeValue(forKey: mouse.button)
            }
        }
    }
}
