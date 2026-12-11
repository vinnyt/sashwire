import SashwireCore

/// A size in whole pixels.
public struct PixelSize: Equatable, Sendable {
    /// Width, in pixels.
    public let width: Int

    /// Height, in pixels.
    public let height: Int

    /// The size `width` × `height` pixels.
    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }
}

/// A display, as the capture adapter reports it.
public struct DisplayInfo: Equatable, Sendable {
    /// The display's ID.
    public let id: UInt32

    /// The display's frame, in global points.
    public let frame: Rect

    /// Pixels per point, such as 2 on a Retina display.
    public let scale: Double

    // The part of the display windows go in, without the menu bar and the
    // Dock, in global points: `frame` when it isn't known.
    let visibleFrame: Rect

    /// Display `id`, covering `frame` at `scale` pixels per point.
    public init(id: UInt32, frame: Rect, scale: Double) {
        self.init(id: id, frame: frame, scale: scale, visibleFrame: nil)
    }

    // Display `id`, covering `frame` at `scale` pixels per point, whose
    // windows go in `visibleFrame`, if known.
    init(id: UInt32, frame: Rect, scale: Double, visibleFrame: Rect?) {
        self.id = id
        self.frame = frame
        self.scale = scale
        self.visibleFrame = visibleFrame ?? frame
    }
}

/// One on-screen window of the shared window's app, as the capture
/// adapter reports it.
public struct AppWindow: Equatable, Sendable {
    /// Its window server number.
    public let windowID: UInt32

    /// Its frame, in global points.
    public let frame: Rect

    /// Its window level, such as 0 for a document and 101 for a pop-up
    /// menu (CGWindowLevel.h).
    public let layer: Int

    /// Window `windowID` at `frame`, at level `layer`.
    public init(windowID: UInt32, frame: Rect, layer: Int) {
        self.windowID = windowID
        self.frame = frame
        self.layer = layer
    }
}

/// Where a shared window is, and the displays it could be on.
public struct WindowSnapshot: Equatable, Sendable {
    /// The window's frame, in global points.
    public let frame: Rect

    /// The displays connected now.
    public let displays: [DisplayInfo]

    /// Its app's on-screen windows, itself included: those a widened
    /// picture leaves out are among them (`CaptureTracking`).
    public let appWindows: [AppWindow]

    /// A window at `frame` among `displays`, whose app has `appWindows` on
    /// screen.
    public init(frame: Rect, displays: [DisplayInfo], appWindows: [AppWindow] = []) {
        self.frame = frame
        self.displays = displays
        self.appWindows = appWindows
    }
}

/// Which windows a capture of the shared window's display shows.
public enum CaptureFilter: Equatable, Sendable {
    /// The shared window's app's windows, but for these, by number, lowest
    /// first.
    case app(excluding: [UInt32])

    /// Whether it leaves any window of the app out.
    var hidesWindows: Bool {
        switch self {
        case .app(let excluded):
            !excluded.isEmpty
        }
    }
}

/// How a capture of the shared window's Open or Save panel is shown: each
/// frame drawn on a canvas over a dimmed, blurred backdrop of the window.
struct PanelPicture: Equatable, Sendable {
    /// The size of the picture sent, in pixels.
    let canvas: PixelSize

    /// Where the panel's frames go in the picture: their left edge, in
    /// pixels.
    let left: Int

    /// Their top edge, in pixels.
    let top: Int
}

/// One part of moving a running capture to a new configuration.
public enum CaptureUpdate: Equatable, Sendable {
    /// Change which windows are captured (`CaptureConfig.filter`).
    case filter

    /// Change the part of the display captured and the frame size.
    case crop
}

/// How to capture a window: which display, which part of it, which
/// windows and at what size.
public struct CaptureConfig: Equatable, Sendable {
    /// The most frames a capture produces each second. A change waits at
    /// most 1/20 s to be captured; a still window produces none, and the
    /// command line sends only the tiles a frame changed.
    public static let maxFramesPerSecond = 20

    /// Whether captures draw the pointer into the picture. They don't: the
    /// viewer sees its own pointer over the terminal, and a drawn one would
    /// change the picture, and send a new frame, whenever the Mac's pointer
    /// moves: on every forwarded press, drag and scroll, and on any move
    /// made at the Mac.
    public static let pointerShown = false

    /// The display to capture.
    public let displayID: UInt32

    /// The part of the display the window covers, in display-local points.
    public let sourceRect: Rect

    /// The size of the frames to produce.
    public let outputSize: PixelSize

    /// The windows captured.
    public let filter: CaptureFilter

    /// How the frames are shown when they are of the shared window's Open
    /// or Save panel; nil when they are the picture as they come.
    let panel: PanelPicture?

    /// Capture `filter`'s windows in `sourceRect` of display `displayID`
    /// into frames of `outputSize`, the picture as they come.
    public init(
        displayID: UInt32, sourceRect: Rect, outputSize: PixelSize,
        filter: CaptureFilter = .app(excluding: [])
    ) {
        self.init(
            displayID: displayID, sourceRect: sourceRect, outputSize: outputSize, filter: filter,
            panel: nil)
    }

    /// Capture `filter`'s windows in `sourceRect` of display `displayID`
    /// into frames of `outputSize`, shown as `panel` says, if given.
    init(
        displayID: UInt32, sourceRect: Rect, outputSize: PixelSize, filter: CaptureFilter,
        panel: PanelPicture?
    ) {
        self.displayID = displayID
        self.sourceRect = sourceRect
        self.outputSize = outputSize
        self.filter = filter
        self.panel = panel
    }

    /// The parts that change from `current` to this configuration, in the
    /// order that never shows a window either leaves out: a filter that
    /// leaves windows out goes on before the crop changes, one that lets
    /// every window back in after it. How the frames are shown (`panel`)
    /// changes nothing in the capture.
    public func updates(from current: CaptureConfig) -> [CaptureUpdate] {
        let cropChanged =
            displayID != current.displayID || sourceRect != current.sourceRect
            || outputSize != current.outputSize
        switch (filter != current.filter, cropChanged) {
        case (false, false):
            return []
        case (false, true):
            return [.crop]
        case (true, false):
            return [.filter]
        case (true, true):
            return filter.hidesWindows ? [.filter, .crop] : [.crop, .filter]
        }
    }

    /// This configuration, capturing `filter`'s windows.
    func filtered(_ filter: CaptureFilter) -> CaptureConfig {
        CaptureConfig(
            displayID: displayID, sourceRect: sourceRect, outputSize: outputSize, filter: filter,
            panel: panel)
    }
}
