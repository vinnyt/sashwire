import Foundation
import SashwireAppCore
import SashwireCore
import Testing

@Suite("Frame assembly")
struct FrameAssemblerTests {
    typealias Fixtures = AppCoreFixtures

    private static let windowID: UInt32 = 42

    @Test("a sample without a new image gives no frame and uses no sequence number")
    func idleSkipped() throws {
        var assembler = FrameAssembler(windowID: Self.windowID)

        let idle = assembler.frame(from: Self.sample(status: .idle))
        let madeFrame = assembler.frame(from: Self.sample())
        let frame = try #require(madeFrame)

        #expect(idle == nil)
        #expect(frame.sequence == 1)
    }

    @Test(
        "only complete samples become frames",
        arguments: [SampleStatus.idle, .blank, .suspended, .started, .stopped]
    )
    func incompleteSkipped(status: SampleStatus) {
        var assembler = FrameAssembler(windowID: Self.windowID)

        #expect(assembler.frame(from: Self.sample(status: status)) == nil)
    }

    @Test("a complete sample that can't be a frame uses no sequence number")
    func rejectedUsesNoSequence() throws {
        var assembler = FrameAssembler(windowID: Self.windowID)

        let short = assembler.frame(from: Self.sample(extraBytes: -1))
        let madeFrame = assembler.frame(from: Self.sample())
        let frame = try #require(madeFrame)

        #expect(short == nil)
        #expect(frame.sequence == 1)
    }

    @Test("frames are numbered from 1 in the order they are made")
    func sequencesIncrease() throws {
        var assembler = FrameAssembler(windowID: Self.windowID)

        let madeFirst = assembler.frame(from: Self.sample())
        let first = try #require(madeFirst)
        let madeSecond = assembler.frame(from: Self.sample())
        let second = try #require(madeSecond)

        #expect([first.sequence, second.sequence] == [1, 2])
    }

    @Test("a complete sample becomes a frame of the shared window with its size and rows")
    func frameFields() throws {
        var assembler = FrameAssembler(windowID: Self.windowID)
        let sample = Self.patterned(Self.sample(width: 3, height: 2, bytesPerRow: 16))

        let madeFrame = assembler.frame(from: sample)
        let frame = try #require(madeFrame)

        #expect(frame.windowID == Self.windowID)
        #expect([frame.width, frame.height, frame.bytesPerRow] == [3, 2, 16])
        #expect(frame.pixels == sample.pixels)
    }

    @Test("a sample larger than one frame message can carry is skipped")
    func overBudgetSkipped() {
        var assembler = FrameAssembler(windowID: Self.windowID)
        // 32,768 × 2,048 = 67,108,864 bytes, over the 67,092,453-byte budget.
        let sample = Self.sample(width: 8192, height: 2048, bytesPerRow: 32768)

        #expect(sample.bytesPerRow * sample.height > CaptureGeometry.maxPixelBytes)
        #expect(assembler.frame(from: sample) == nil)
    }

    @Test("a sample one row under the frame budget is kept")
    func underBudgetKept() {
        var assembler = FrameAssembler(windowID: Self.windowID)
        let sample = Self.sample(width: 8192, height: 2047, bytesPerRow: 32768)

        #expect(assembler.frame(from: sample) != nil)
    }

    @Test("a row length so large its image size would overflow is skipped")
    func hugeRowsSkipped() {
        var assembler = FrameAssembler(windowID: Self.windowID)
        let sample = CapturedSample(
            status: .complete, width: 1, height: 2, bytesPerRow: .max,
            pixels: Data(count: 8), dirtyRects: [])

        #expect(assembler.frame(from: sample) == nil)
    }

    @Test("a sample whose pixels are shorter than its rows say is skipped")
    func shortBufferSkipped() {
        var assembler = FrameAssembler(windowID: Self.windowID)
        let sample = Self.sample(width: 3, height: 2, bytesPerRow: 16, extraBytes: -1)

        #expect(assembler.frame(from: sample) == nil)
    }

    @Test("bytes past the last row are trimmed off")
    func trimsExtraBytes() throws {
        var assembler = FrameAssembler(windowID: Self.windowID)
        let sample = Self.patterned(
            Self.sample(width: 3, height: 2, bytesPerRow: 16, extraBytes: 10))

        let madeFrame = assembler.frame(from: sample)
        let frame = try #require(madeFrame)

        #expect(frame.pixels.count == 16 * 2)
        #expect(frame.pixels == sample.pixels.prefix(16 * 2))
    }

    @Test("a sample whose rows are too short for their pixels is skipped")
    func narrowRowsSkipped() {
        var assembler = FrameAssembler(windowID: Self.windowID)
        let sample = Self.sample(width: 4, height: 2, bytesPerRow: 15)

        #expect(assembler.frame(from: sample) == nil)
    }

    @Test(
        "a sample with a side of no pixels or over 8192 pixels is skipped",
        arguments: [(0, 10), (8193, 10), (10, 0), (10, 8193)]
    )
    func badDimensionsSkipped(width: Int, height: Int) {
        var assembler = FrameAssembler(windowID: Self.windowID)
        let sample = Self.sample(width: width, height: height, bytesPerRow: max(width, 1) * 4)

        #expect(assembler.frame(from: sample) == nil)
    }

    @Test("dirty rects become the frame's, rounded out and clamped like capture geometry's")
    func dirtyRectsConverted() throws {
        var assembler = FrameAssembler(windowID: Self.windowID)
        let rects = [Fixtures.rect(0.5, 1.5, 2, 1), Fixtures.rect(-4, 0, 6, 9)]
        let sample = Self.sample(width: 3, height: 2, bytesPerRow: 12, dirtyRects: rects)

        let madeFrame = assembler.frame(from: sample)
        let frame = try #require(madeFrame)

        #expect(
            frame.dirtyRects == CaptureGeometry.dirtyRects(rects, frameWidth: 3, frameHeight: 2))
        #expect(!frame.dirtyRects.isEmpty)
    }

    // A sample whose pixels are `bytesPerRow` × `height` zero bytes plus
    // `extraBytes`.
    private static func sample(
        status: SampleStatus = .complete,
        width: Int = 2,
        height: Int = 2,
        bytesPerRow: Int = 8,
        extraBytes: Int = 0,
        dirtyRects: [Rect] = []
    ) -> CapturedSample {
        let count = bytesPerRow * height + extraBytes
        return CapturedSample(
            status: status,
            width: width,
            height: height,
            bytesPerRow: bytesPerRow,
            pixels: Data(count: count),
            dirtyRects: dirtyRects
        )
    }

    // `sample` with each pixel byte different from its neighbours, so a
    // copy of the wrong bytes shows.
    private static func patterned(_ sample: CapturedSample) -> CapturedSample {
        CapturedSample(
            status: sample.status,
            width: sample.width,
            height: sample.height,
            bytesPerRow: sample.bytesPerRow,
            pixels: Data((0..<sample.pixels.count).map { UInt8(truncatingIfNeeded: $0) }),
            dirtyRects: sample.dirtyRects
        )
    }
}
