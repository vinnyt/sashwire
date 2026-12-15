import SashwireCore
import Testing

@testable import SashwireCLI

@Suite("Image bands")
struct ImageBandTests {
    @Test("the lowest band starts just above the probe's id, as 1.1's tiles do")
    func lowest() {
        #expect(ImageBand.lowest.firstID == KittyGraphics.probeImageID + 1)
        #expect(ImageBand.lowest.imageID(tile: 5) == 37)
    }

    @Test("bands follow each other without overlap")
    func noOverlap() {
        #expect(ImageBand(index: 1)?.firstID == 65_568)
        #expect(ImageBand.lowest.imageID(tile: 65_535) == 65_567)
    }

    @Test("a tile outside the band has no id", arguments: [-1, 65_536])
    func outside(tile: Int) {
        #expect(ImageBand.lowest.imageID(tile: tile) == nil)
    }

    @Test("the last band ends within UInt32, and there is none past it")
    func lastBand() {
        #expect(ImageBand(index: 65_534)?.imageID(tile: 65_535) == 4_294_901_791)
        #expect(ImageBand(index: 65_535) == nil)
    }

    @Test("a band's ids for a number of tiles stay in the band")
    func ids() {
        #expect(ImageBand.lowest.ids(tiles: 3) == 32..<35)
        #expect(ImageBand.lowest.ids(tiles: 0).isEmpty)
        #expect(ImageBand.lowest.ids(tiles: -2).isEmpty)
        #expect(ImageBand.lowest.ids(tiles: 70_000) == 32..<65_568)
    }

    @Test("clearing every image is 1.1's delete all")
    func clearAll() {
        #expect(ImageClearing.all.command == KittyGraphics.deleteAll)
    }

    @Test("clearing ids deletes each by id, and nothing for none")
    func clearIDs() {
        #expect(
            ImageClearing.ids(32..<35).command
                == [32, 33, 34].map(KittyGraphics.delete(imageID:)).joined())
        #expect(ImageClearing.ids(32..<32).command.isEmpty)
    }
}
