/// A position with the origin at the top left and y growing downward.
///
/// The unit depends on the space: terminal pixels, frame pixels or global
/// display points. Setup's AppKit values use the bottom-left origin, y up;
/// their doc comments say so.
public struct Point: Equatable, Sendable {
    /// Horizontal position, growing rightward.
    public let x: Double

    /// Vertical position, growing downward.
    public let y: Double

    /// Creates a point from its two coordinates.
    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

/// A width and height, in the same unit as the points they go with.
public struct Size: Equatable, Sendable {
    /// Horizontal extent.
    public let width: Double

    /// Vertical extent.
    public let height: Double

    /// Creates a size from its two extents.
    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }
}

/// An axis-aligned rectangle: its top-left corner and its size.
///
/// Setup's AppKit values use the bottom-left origin, y up; their doc
/// comments say so.
public struct Rect: Equatable, Sendable {
    /// Top-left corner.
    public let origin: Point

    /// Width and height, extending right and down from `origin`.
    public let size: Size

    /// Creates a rectangle from its top-left corner and size.
    public init(origin: Point, size: Size) {
        self.origin = origin
        self.size = size
    }
}

extension Point {
    /// The origin, (0, 0).
    static let zero = Point(x: 0, y: 0)

    /// True when both coordinates are finite (not NaN or infinite).
    var isFinite: Bool { x.isFinite && y.isFinite }
}

extension Size {
    /// No width and no height.
    static let zero = Size(width: 0, height: 0)

    /// True when both extents are finite and greater than zero, so the
    /// size can be divided by.
    var hasArea: Bool {
        width.isFinite && height.isFinite && width > 0 && height > 0
    }
}

extension Rect {
    /// True when the origin and both extents are finite.
    var isFinite: Bool {
        origin.isFinite && size.width.isFinite && size.height.isFinite
    }
}
