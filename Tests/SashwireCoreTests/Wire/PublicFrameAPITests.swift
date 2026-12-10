import Foundation
import SashwireCore
import Testing

// A plain import, not @testable: this file sees only SashwireCore's public
// API, so it stops compiling if the app or CLI can no longer build frames.
@Suite("Public frame API")
struct PublicFrameAPITests {
    @Test("frames and dirty rects can be built and encoded outside the module")
    func buildsFrames() throws {
        let rect = PixelRect(x: 1, y: 0, width: 1, height: 1)
        let frame = Frame(
            windowID: 7,
            sequence: 3,
            width: 2,
            height: 1,
            bytesPerRow: 8,
            dirtyRects: [rect],
            pixels: Data(0..<8)
        )

        #expect(frame.dirtyRects == [rect])
        #expect(try WireEncoder.encode(.frame(frame)).last == frame.pixels)
    }
}
