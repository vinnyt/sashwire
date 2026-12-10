import Foundation
import SashwireCore

/// Makes the backdrop the shared window's Open or Save panel is shown
/// over.
public protocol BackdropMaking: Sendable {
    /// `frame`'s image scaled to fill `size`, keeping its aspect ratio and
    /// centred (what overflows is cut off), then dimmed and blurred:
    /// `size.height` rows of `size.width` × 4 bytes of BGRA8, with no
    /// padding. Nil when it can't be made.
    func backdrop(of frame: Frame, size: PixelSize) -> Data?
}

/// The picture a share sends.
///
/// The window's frames pass through as they come. While the capture is of
/// the window's Open or Save panel (`CaptureConfig.panel`), each panel
/// frame is drawn on a canvas over a backdrop: the window's last frame,
/// dimmed and blurred once by `BackdropMaking` when the panel is first
/// shown, and again only for a canvas of another size. A frame not of the
/// panel's size, such as one in flight from before, is dropped meanwhile.
///
/// ```
/// window frames ──────────────────────────────▶ sent as they come
/// panel shown:   backdrop = blur(last window frame), once
/// panel frames ─▶ backdrop + frame at (left, top) ─▶ sent
/// ```
///
/// With no window frame yet, or no backdrop made, the backdrop is opaque
/// black. A drawn picture keeps its panel frame's sequence number and
/// marks the whole picture changed. A panel frame that wouldn't fit its
/// place on the canvas, or holds fewer bytes than its rows, is dropped.
/// Each picture comes with the configuration it shows, so input is mapped
/// onto the picture the terminal is sent, not the capture's next one. The
/// window's picture follows a new configuration before the capture does,
/// as menus open and close: until a frame of the new one comes, a window
/// frame of the size of one applied since the last frame of its own, the
/// latest of that size (up to `inFlightLimit` are kept), and not the new
/// one's, is taken to show that one, being in flight from before. Frames
/// come in order, so one of an earlier configuration ends those before;
/// one of the new one's size maps by it, ending those up to the latest of
/// that size.
actor SharePicture {
    /// The most configurations kept whose frames may still be in flight.
    static let inFlightLimit = 4

    /// A picture to send.
    struct Picture: Equatable, Sendable {
        /// Its frame.
        let frame: Frame

        /// The capture configuration it shows; nil for the one the share
        /// started with.
        let config: CaptureConfig?
    }

    // A shown panel: how its frames are drawn, their size and the
    // backdrop, `picture.canvas`-sized rows with no padding.
    private struct Shown {
        let picture: PanelPicture
        let frameSize: PixelSize
        let backdrop: Data
    }

    private let backdrops: any BackdropMaking
    private let start: CaptureConfig?
    private var config: CaptureConfig?
    private var shown: Shown?
    private var lastWindowFrame: Frame?

    // The window's configurations applied before `config`, oldest first,
    // whose frames may still come; none once one of `config` came of a
    // size none of them has, or since the last that was a panel's.
    private var earlier: [CaptureConfig] = []

    /// A picture whose backdrops `backdrops` makes, showing the window's
    /// frames, captured as `start` if given, until a configuration with a
    /// panel comes.
    init(backdrops: any BackdropMaking, start: CaptureConfig? = nil) {
        self.backdrops = backdrops
        self.start = start
    }

    /// Whether it shows a panel over a backdrop.
    var showsPanel: Bool {
        shown != nil
    }

    /// Follows capture configuration `config`: shows its panel, if it has
    /// one, else the window's frames again. The backdrop is kept while the
    /// canvas keeps its size.
    func reconfigure(_ config: CaptureConfig) {
        if let outgoing = self.config ?? start, outgoing.panel == nil {
            earlier = Array((earlier + [outgoing]).suffix(Self.inFlightLimit))
        } else {
            earlier = []
        }
        self.config = config
        guard let picture = config.panel else {
            shown = nil
            return
        }

        let backdrop =
            shown.flatMap { $0.picture.canvas == picture.canvas ? $0.backdrop : nil }
            ?? makeBackdrop(picture.canvas)
        shown = Shown(picture: picture, frameSize: config.outputSize, backdrop: backdrop)
    }

    /// The picture to send for captured `frame`; nil to send none.
    func picture(of frame: Frame) -> Picture? {
        guard let shown else {
            lastWindowFrame = frame
            return Picture(frame: frame, config: windowConfig(of: frame))
        }

        guard Int(frame.width) == shown.frameSize.width,
            Int(frame.height) == shown.frameSize.height, Self.fits(frame, on: shown)
        else {
            return nil
        }

        return Picture(frame: Self.draw(frame, on: shown), config: config)
    }

    // The configuration window frame `frame` shows, told by its size: the
    // latest of `earlier` of that size, dropping those before it, else
    // `config`. A frame of `config`'s size may be `config`'s or an earlier
    // one's of that size: it maps by `config`, keeping the changes after
    // that one in flight.
    private func windowConfig(of frame: Frame) -> CaptureConfig? {
        let size = PixelSize(width: Int(frame.width), height: Int(frame.height))
        let index = earlier.lastIndex { $0.outputSize == size }
        if size == config?.outputSize {
            earlier = index.map { Array(earlier[($0 + 1)...]) } ?? []
            return config
        }

        guard let index else {
            return config
        }
        earlier.removeFirst(index)
        return earlier[0]
    }

    // The backdrop for a `canvas`-sized picture: the window's last frame
    // made into one, or opaque black when there is none or it doesn't
    // come back that size.
    private func makeBackdrop(_ canvas: PixelSize) -> Data {
        let bytes = canvas.width * canvas.height * Frame.bytesPerPixel
        if let lastWindowFrame,
            let made = backdrops.backdrop(of: lastWindowFrame, size: canvas),
            made.count == bytes
        {
            return made
        }

        // BGRA: every fourth byte, alpha, opaque.
        var black = [UInt8](repeating: 0, count: bytes)
        for alpha in stride(from: Frame.bytesPerPixel - 1, to: bytes, by: Frame.bytesPerPixel) {
            black[alpha] = .max
        }
        return Data(black)
    }

    // Whether `frame`'s rows fit its place on `shown`'s canvas, and its
    // pixels hold them, so drawing it stays inside both buffers.
    private static func fits(_ frame: Frame, on shown: Shown) -> Bool {
        let picture = shown.picture
        let frameRow = Int(frame.width) * Frame.bytesPerPixel
        return picture.left >= 0 && picture.top >= 0
            && picture.left + Int(frame.width) <= picture.canvas.width
            && picture.top + Int(frame.height) <= picture.canvas.height
            && Int(frame.bytesPerRow) >= frameRow
            && frame.pixels.count >= (Int(frame.height) - 1) * Int(frame.bytesPerRow) + frameRow
    }

    // `frame`'s rows, without their padding, copied over `shown`'s
    // backdrop at its place, which `fits` checked.
    private static func draw(_ frame: Frame, on shown: Shown) -> Frame {
        let canvas = shown.picture.canvas
        let canvasRow = canvas.width * Frame.bytesPerPixel
        let frameRow = Int(frame.width) * Frame.bytesPerPixel
        let source = Int(frame.bytesPerRow)
        var pixels = shown.backdrop
        pixels.withUnsafeMutableBytes { target in
            frame.pixels.withUnsafeBytes { rows in
                guard let into = target.baseAddress, let from = rows.baseAddress else {
                    return
                }

                for row in 0..<Int(frame.height) {
                    let offset =
                        (shown.picture.top + row) * canvasRow
                        + shown.picture.left * Frame.bytesPerPixel
                    (into + offset).copyMemory(from: from + row * source, byteCount: frameRow)
                }
            }
        }
        return Frame(
            windowID: frame.windowID, sequence: frame.sequence, width: UInt32(canvas.width),
            height: UInt32(canvas.height), bytesPerRow: UInt32(canvasRow), dirtyRects: [],
            pixels: pixels)
    }
}
