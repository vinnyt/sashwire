import SashwireCore

/// A drag or release of a held button that maps off the part of a window
/// its press may land on, or a release past the picture's edge
/// (`InputState.stray(of:geometry:)`).
struct StrayEvent: Equatable {
    /// Where it maps, in global points; nil past the picture's edge
    /// (`MouseEvent.isPastEdge`), where nothing may take it.
    let point: Point?

    /// Where a drag would be kept on its press's part; nil for a release.
    let kept: Point?

    /// The part its press may land on.
    let part: RoundedFrame
}

/// Where the injector lets a `StrayEvent` go.
enum StrayLanding: Equatable {
    /// Where it maps, onto this part of a window, where a press may land
    /// now, such as a menu the press opened.
    case onto(RoundedFrame)

    /// A drag kept on its press's part (`RoundedFrame.clamped`), where a
    /// press would land on that part.
    case kept

    /// Where the pointer last went: a release goes up there, or at its
    /// press if its last drag went onto another part (a menu's item) or a
    /// menu lies there, so nothing there is picked; a drag is dropped.
    case unmoved

    /// The part of a window it goes onto, if decided so.
    var area: RoundedFrame? {
        guard case .onto(let area) = self else {
            return nil
        }
        return area
    }
}

/// The part of a window a press may land on (`FocusReport.pressArea`),
/// and whether it is one of the app's menus, whose item a press there
/// picks on release.
struct PressPart: Equatable {
    /// The part, in global points.
    let frame: RoundedFrame

    /// Whether the window server found one of the app's menus there.
    let isMenu: Bool

    /// The window the window server found there.
    let window: ScreenWindow
}
