/// What happens to a point outside a picture or frame when it is mapped.
///
/// Presses, moves and scrolls use `inside`, so nothing outside the window
/// is clicked; releases and drags of a pressed button use `toEdge`, so a
/// drag that leaves the window still ends.
public enum EdgeClamp: Equatable, Sendable {
    /// A point outside is dropped.
    case inside

    /// A point outside is moved to the nearest edge inside.
    case toEdge
}
