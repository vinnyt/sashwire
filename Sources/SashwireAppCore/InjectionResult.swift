// What injecting one event did.

/// Why an event wasn't posted.
enum DropReason: Equatable {
    /// The share stopped.
    case stopped

    /// The shared window couldn't be confirmed focused, or the press's
    /// wait, its hit test included, ran past its deadline.
    case unfocused

    /// A press or scroll that would land on no window that may take it
    /// (`FocusReport.pressArea`), such as another app's window, another
    /// window of the app or past a window's rounded corner, or that maps
    /// to no point, as on the backdrop of an Open or Save panel.
    case outsideWindow

    /// An Open or Save panel has the focus, and Sashwire may control only
    /// chosen apps: macOS runs these panels in a process of its own, which
    /// can't be chosen.
    case systemPanel

    /// The event plans no input.
    case nothingToPost
}

/// What injecting an event did.
enum InjectionResult: Equatable {
    /// Its input was posted.
    case posted

    /// It was dropped.
    case dropped(DropReason)
}
