import CoreMedia
import CoreVideo
import Foundation
import SashwireAppCore
import SashwireCore
@preconcurrency import ScreenCaptureKit
import Synchronization

/// Captures single windows with ScreenCaptureKit: one `SCStream` per
/// capture.
public struct ScreenCaptureService: CaptureService {
    /// A service that starts a new stream for each capture.
    public init() {}

    /// Captures display `config.displayID` filtered to window `windowID`'s
    /// app, less the windows `config.filter` leaves out, cropped to
    /// `config.sourceRect`, into frames of `config.outputSize`. Throws
    /// `.noSuchWindow` when the window, its app or the display isn't on
    /// screen now.
    public func start(windowID: UInt32, config: CaptureConfig, sink: FrameSink)
        async throws(CaptureError) -> any CaptureStream
    {
        let filter = try await Self.filter(windowID: windowID, config: config)
        let output = StreamOutput(windowID: windowID, sink: sink)
        let stream = SCStream(
            filter: filter, configuration: StreamSettings.make(config), delegate: output)
        do {
            try stream.addStreamOutput(output, type: .screen, sampleHandlerQueue: output.queue)
            try await stream.startCapture()
        } catch {
            throw CaptureError(screenCaptureError: error)
        }

        let makeFilter: ScreenCaptureStream.FilterMaking = { next throws(CaptureError) in
            try await Self.filter(windowID: windowID, config: next)
        }
        return ScreenCaptureStream(
            stream: stream, output: output, config: config, makeFilter: makeFilter)
    }

    // Display `config.displayID` with the windows of window `windowID`'s
    // app that `config.filter` captures. A window it leaves out that is no
    // longer on screen needs no leaving out.
    private static func filter(windowID: UInt32, config: CaptureConfig)
        async throws(CaptureError) -> SCContentFilter
    {
        let displayID = config.displayID
        let content: SCShareableContent
        do throws(CatalogError) {
            content = try await ShareableContent.onScreen()
        } catch {
            throw CaptureError(error)
        }

        guard let window = content.windows.first(where: { $0.windowID == windowID }),
            let app = window.owningApplication,
            let display = content.displays.first(where: { $0.displayID == displayID })
        else {
            throw .noSuchWindow
        }

        switch config.filter {
        case .app(let excluded):
            let left = content.windows.filter { excluded.contains($0.windowID) }
            return SCContentFilter(display: display, including: [app], exceptingWindows: left)
        }
    }
}

// A running capture: its stream, the output that receives its samples,
// the configuration last applied, and how to filter it to a configuration.
private final class ScreenCaptureStream: CaptureStream {
    typealias FilterMaking =
        @Sendable (CaptureConfig) async throws(CaptureError) -> SCContentFilter

    private let stream: SCStream

    // ScreenCaptureKit doesn't say it keeps its output and delegate alive,
    // so the capture does.
    private let output: StreamOutput

    private let applied: Mutex<CaptureConfig>
    private let makeFilter: FilterMaking

    init(
        stream: SCStream, output: StreamOutput, config: CaptureConfig,
        makeFilter: @escaping FilterMaking
    ) {
        self.stream = stream
        self.output = output
        applied = Mutex(config)
        self.makeFilter = makeFilter
    }

    // Takes the parts of `config` that changed, in the order
    // `CaptureConfig.updates(from:)` gives. Only the capture's tracker
    // applies, one configuration at a time.
    func apply(_ config: CaptureConfig) async throws(CaptureError) {
        let current = applied.withLock { $0 }
        for update in config.updates(from: current) {
            switch update {
            case .filter:
                let filter = try await makeFilter(config)
                try await Self.run { try await self.stream.updateContentFilter(filter) }
            case .crop:
                try await Self.run {
                    try await self.stream.updateConfiguration(StreamSettings.make(config))
                }
            }
        }
        applied.withLock { $0 = config }
    }

    // Runs one ScreenCaptureKit update, its error as a `CaptureError`.
    private static func run(_ update: () async throws -> Void) async throws(CaptureError) {
        do {
            try await update()
        } catch {
            throw CaptureError(screenCaptureError: error)
        }
    }

    func stop() async {
        // Nothing is left to do on an error: the stream goes with this
        // capture either way, and one that stopped on its own (attempt to
        // stop a stopped stream) already ended its sink.
        try? await stream.stopCapture()
    }
}

// `CaptureConfig` as ScreenCaptureKit's stream configuration.
private enum StreamSettings {
    // At most `CaptureConfig.maxFramesPerSecond` frames a second.
    static let frameInterval = CMTime(
        value: 1, timescale: CMTimeScale(CaptureConfig.maxFramesPerSecond))

    static func make(_ config: CaptureConfig) -> SCStreamConfiguration {
        let settings = SCStreamConfiguration()
        settings.sourceRect = CGRect(config.sourceRect)
        settings.width = config.outputSize.width
        settings.height = config.outputSize.height
        settings.pixelFormat = kCVPixelFormatType_32BGRA
        settings.minimumFrameInterval = frameInterval
        settings.showsCursor = CaptureConfig.pointerShown
        return settings
    }
}

// Receives one stream's samples on its own serial queue, and passes the
// frames `FrameAssembler` makes of them to the sink.
private final class StreamOutput: NSObject, SCStreamOutput, SCStreamDelegate, Sendable {
    private static let queueLabel = "org.vinnyt.sashwire.capture"

    // Where ScreenCaptureKit calls the output, one sample at a time.
    let queue = DispatchQueue(label: queueLabel)

    private let sink: FrameSink
    private let assembler: Mutex<FrameAssembler>

    init(windowID: UInt32, sink: FrameSink) {
        self.sink = sink
        assembler = Mutex(FrameAssembler(windowID: windowID))
    }

    func stream(
        _ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
        of type: SCStreamOutputType
    ) {
        guard type == .screen, let sample = SampleReader.sample(from: sampleBuffer) else {
            return
        }

        guard let frame = assembler.withLock({ $0.frame(from: sample) }) else {
            return
        }

        sink.deliver(frame)
    }

    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        sink.end(.failed)
    }
}

// ScreenCaptureKit's samples as `CapturedSample`s.
private enum SampleReader {
    // `sampleBuffer` as a sample; nil when it is invalid or its status is
    // missing or unknown. One without a readable BGRA8 image has no pixels.
    static func sample(from sampleBuffer: CMSampleBuffer) -> CapturedSample? {
        guard sampleBuffer.isValid, let info = frameInfo(of: sampleBuffer),
            let rawStatus = info[.status] as? Int,
            let frameStatus = SCFrameStatus(rawValue: rawStatus),
            let status = sampleStatus(frameStatus)
        else {
            return nil
        }

        let image = sampleBuffer.imageBuffer.flatMap(copiedImage) ?? .empty
        return CapturedSample(
            status: status,
            width: image.width,
            height: image.height,
            bytesPerRow: image.bytesPerRow,
            pixels: image.pixels,
            dirtyRects: dirtyRects(in: info)
        )
    }

    // The frame info ScreenCaptureKit attaches to the sample.
    private static func frameInfo(of sampleBuffer: CMSampleBuffer) -> [SCStreamFrameInfo: Any]? {
        let attachments = CMSampleBufferGetSampleAttachmentsArray(
            sampleBuffer, createIfNecessary: false)
        return (attachments as? [[SCStreamFrameInfo: Any]])?.first
    }

    private static func sampleStatus(_ status: SCFrameStatus) -> SampleStatus? {
        switch status {
        case .complete:
            return .complete
        case .idle:
            return .idle
        case .blank:
            return .blank
        case .suspended:
            return .suspended
        case .started:
            return .started
        case .stopped:
            return .stopped
        @unknown default:
            return nil
        }
    }

    // The changed areas, already in the frame's pixels (SCStream.h,
    // `SCStreamFrameInfoDirtyRects`). The header documents `NSValue`s of
    // `CGRect`; CoreGraphics' dictionary form is read too. Empty, which
    // means unknown, when they are missing or any isn't a rect.
    private static func dirtyRects(in info: [SCStreamFrameInfo: Any]) -> [Rect] {
        let value = info[.dirtyRects]
        if let rects = value as? [CGRect] {
            return rects.map(Rect.init)
        }

        guard let dictionaries = value as? [NSDictionary] else {
            return []
        }

        let rects = dictionaries.compactMap { CGRect(dictionaryRepresentation: $0) }
        guard rects.count == dictionaries.count else {
            return []
        }

        return rects.map(Rect.init)
    }

    // The image in `buffer`, copied out while it is locked; nil unless it
    // is BGRA8 with a readable base address.
    //
    // The one pointer exception the design allows ("Other rules"): a copy
    // of `bytesPerRow` × `height` bytes, the buffer's whole BGRA8 image.
    // Everything after the copy is tested in SashwireAppCore.
    private static func copiedImage(_ buffer: CVPixelBuffer) -> CopiedImage? {
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA,
            CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess
        else {
            return nil
        }

        // Unlocks on every path once locked.
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let baseAddress = CVPixelBufferGetBaseAddress(buffer) else {
            return nil
        }

        let height = CVPixelBufferGetHeight(buffer)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
        return CopiedImage(
            width: CVPixelBufferGetWidth(buffer),
            height: height,
            bytesPerRow: bytesPerRow,
            pixels: Data(bytes: baseAddress, count: bytesPerRow * height)
        )
    }
}

// An image copied out of a pixel buffer.
private struct CopiedImage {
    // No image.
    static let empty = CopiedImage(width: 0, height: 0, bytesPerRow: 0, pixels: Data())

    let width: Int
    let height: Int
    let bytesPerRow: Int
    let pixels: Data
}
