import AppKit
import Testing

@testable import SashwireMac

@Suite("Card picture")
@MainActor
struct CardPictureTests {
    private static let half: CGFloat = 0.5

    // A card with one line of half-opaque text.
    private static func card() -> NSView {
        let label = SetupViews.label(
            "Remote Login", size: 40, weight: .black, color: .black.withAlphaComponent(half))
        let card = CardView(
            label, insets: NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10),
            style: CardStyle(fill: .clear, edge: .clear, edgeWidth: 0, radius: 0))
        card.frame = NSRect(origin: .zero, size: card.fittingSize)
        card.layoutSubtreeIfNeeded()
        return card
    }

    // How opaque `bitmap` is in every pixel, row by row from the top.
    private static func opacity(of bitmap: NSBitmapImageRep) -> [[CGFloat]] {
        (0..<bitmap.pixelsHigh).map { line in
            (0..<bitmap.pixelsWide).map { bitmap.colorAt(x: $0, y: line)?.alphaComponent ?? 0 }
        }
    }

    // The smallest area, in pixels, that holds all that is drawn; nil if
    // nothing is.
    private static func inkedArea(of bitmap: NSBitmapImageRep) -> CGRect? {
        let lines = opacity(of: bitmap)
        let rows = lines.indices.filter { row in lines[row].contains { $0 > 0.05 } }
        let columns = lines.flatMap { line in line.indices.filter { line[$0] > 0.05 } }
        guard let top = rows.first, let bottom = rows.last, let left = columns.min(),
            let right = columns.max()
        else {
            return nil
        }

        return CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
    }

    // Text drawn twice would be 0.75 opaque: it would lighten visibly as a
    // page change ends and the card itself shows again.
    @Test("half-opaque text is half opaque in the picture")
    func textIsDrawnOnce() throws {
        let bitmap = try #require(CardPicture(of: Self.card()).bitmap())

        let most = Self.opacity(of: bitmap).flatMap(\.self).max() ?? 0

        #expect(abs(most - Self.half) < 0.02)
    }

    @Test("the text is where AppKit draws it, and the card stays as it was")
    func textIsInPlace() throws {
        let card = Self.card()
        let captured = try #require(card.bitmapImageRepForCachingDisplay(in: card.bounds))
        card.cacheDisplay(in: card.bounds, to: captured)

        let bitmap = try #require(CardPicture(of: card).bitmap())

        let drawn = try #require(Self.inkedArea(of: bitmap))
        let expected = try #require(Self.inkedArea(of: captured))
        #expect(expected.insetBy(dx: -1, dy: -1).contains(drawn))
        #expect(drawn.insetBy(dx: -1, dy: -1).contains(expected))
        #expect(card.subviews.allSatisfy { $0.alphaValue == 1 })
    }
}
