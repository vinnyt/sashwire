import SashwireCore

/// The Kitty image ids one pane draws its frame's tiles with: tile n is
/// image `firstID + n`. Bands follow each other without overlap, above
/// the probe's id, so a pane never replaces or deletes another's images
/// by id, and no tile is taken for the probe:
///
///     band 0 (the lowest, as 1.1's tiles):  32 ..< 65 568
///     band 1:                           65 568 ..< 131 104
///     band 65 534, the last:     4 294 836 256 ..< 4 294 901 792
struct ImageBand: Hashable, Sendable {
    /// How many ids a band holds: the most tiles a frame drawn with it can
    /// have.
    static let size: UInt32 = 65_536

    /// The band 1.1 draws every tile with.
    static let lowest = ImageBand(checked: 0)

    /// The first id a band can hold: just above the probe's.
    private static let firstOfAll = KittyGraphics.probeImageID + 1

    /// The last band whose ids, and the end of their range, fit in
    /// `UInt32`: 65 534.
    private static let lastIndex = (UInt32.max - firstOfAll - size) / size

    /// The band's place, from 0 for the lowest.
    let index: UInt32

    /// Band `index`; nil past 65 534, whose ids would pass `UInt32.max`.
    init?(index: UInt32) {
        guard index <= Self.lastIndex else {
            return nil
        }

        self.init(checked: index)
    }

    /// Band `index`, which is at most `lastIndex`.
    private init(checked index: UInt32) {
        self.index = index
    }

    /// The image id of tile 0.
    var firstID: UInt32 {
        Self.firstOfAll + index * Self.size
    }

    /// The image id of tile `tile`; nil for a tile outside `0 ..< size`.
    func imageID(tile: Int) -> UInt32? {
        guard (0..<Int(Self.size)).contains(tile) else {
            return nil
        }

        return firstID + UInt32(tile)
    }

    /// The ids of the first `count` tiles, `count` clamped to `0 ... size`.
    func ids(tiles count: Int) -> Range<UInt32> {
        let clamped = UInt32(min(max(count, 0), Int(Self.size)))
        return firstID..<(firstID + clamped)
    }
}

/// How a pane deletes its images before it draws a frame whole, or as it
/// leaves a window.
enum ImageClearing: Equatable, Sendable {
    /// Every image (`a=d,d=A`), as 1.1 does: the pane fills the terminal,
    /// so every image is its own.
    case all

    /// Each of these ids (`a=d,d=I`), and nothing for an empty range: the
    /// pane sits beside another, whose images stay.
    case ids(Range<UInt32>)

    /// The command that deletes them.
    var command: String {
        switch self {
        case .all:
            return KittyGraphics.deleteAll
        case .ids(let ids):
            return ids.map(KittyGraphics.delete(imageID:)).joined()
        }
    }
}
