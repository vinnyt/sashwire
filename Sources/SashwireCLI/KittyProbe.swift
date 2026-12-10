import SashwireCore

/// Whether the probe also asks the terminal for its cell size.
public enum CellSizeQuery: Sendable {
    /// Ask: the terminal reported its size in cells but not in pixels.
    case ask

    /// Don't ask: the cell size is already known.
    case skip
}

/// What a terminal that shows Kitty graphics told the probe.
public struct TerminalFeatures: Equatable, Sendable {
    /// The cell size it reported, or `nil` if it sent none.
    public let cellSize: CellSize?

    /// The input modes to turn on while showing.
    public let modes: InputModes

    /// Features with `cellSize` and `modes`.
    public init(cellSize: CellSize?, modes: InputModes) {
        self.cellSize = cellSize
        self.modes = modes
    }
}

/// What the probe found out about the terminal.
public enum ProbeResult: Equatable, Sendable {
    /// The terminal shows Kitty graphics, with these features.
    case supported(TerminalFeatures)

    /// The terminal doesn't show Kitty graphics.
    case unsupported
}

/// Detects Kitty graphics support at startup, the input modes, and
/// optionally the cell size.
///
/// Write `query` once, then feed `handle(_:)` everything the terminal sends
/// until it returns a result. The query ends with a primary device
/// attributes request (DA1), which every terminal answers after the
/// earlier ones, so its answer ends the probe: supported only if the
/// graphics query was accepted before it. A keyboard flags reply means
/// Kitty keys, otherwise legacy ones; mode 1016 reported set, reset or
/// permanently set means pixel mouse positions, otherwise cells. No answer
/// within `timeout` counts as unsupported.
public struct KittyProbe: Sendable {
    /// How long to wait for the DA1 answer.
    public static let timeout: Duration = .seconds(2)

    /// SGR-pixel mouse mode, whose setting the query asks for.
    private static let pixelMouseMode = 1016

    /// Settings of mode 1016 that show the terminal can report pixels.
    private static let pixelSettings: Set<ModeSetting> = [.set, .reset, .permanentlySet]

    /// Whether `query` asks for the cell size.
    private let cellSizeQuery: CellSizeQuery

    /// Whether the last reply to the graphics query accepted it.
    private var isAccepted = false

    /// The cell size the terminal reported, if any.
    private var cellSize: CellSize?

    /// How keys come: Kitty once the terminal reported keyboard flags.
    private var keyboard = KeyboardProtocol.legacy

    /// How mouse positions come, from the last report of mode 1016.
    private var mouse = MouseEncoding.cells

    /// A probe that asks for the cell size or skips it.
    public init(cellSize: CellSizeQuery) {
        cellSizeQuery = cellSize
    }

    /// The whole probe, sent in one write: the Kitty graphics query, the
    /// cell size query when asked for, the keyboard flags and mode 1016
    /// queries, then DA1.
    public var query: String {
        let inputQueries = TerminalControl.keyboardQuery + TerminalControl.pixelMouseQuery
        switch cellSizeQuery {
        case .ask:
            return KittyGraphics.query + TerminalControl.cellSizeQuery + inputQueries
                + TerminalControl.deviceAttributesQuery
        case .skip:
            return KittyGraphics.query + inputQueries + TerminalControl.deviceAttributesQuery
        }
    }

    /// Takes in one thing the terminal sent. Returns the result when
    /// `input` is the DA1 answer, which ends the probe, and `nil` before
    /// that.
    ///
    /// Only a graphics reply for the query's image id counts, and only a
    /// mode report for mode 1016; other replies and input are ignored.
    public mutating func handle(_ input: TerminalInput) -> ProbeResult? {
        switch input {
        case .graphicsReply(KittyGraphics.probeImageID, let message):
            isAccepted = message == KittyGraphics.probeAccepted
        case .cellSize(let width, let height):
            cellSize = CellSize(width: width, height: height)
        case .keyboardFlags:
            keyboard = .kitty
        case .modeReport(Self.pixelMouseMode, let setting):
            mouse = Self.pixelSettings.contains(setting) ? .pixels : .cells
        case .deviceAttributes:
            return isAccepted ? .supported(features) : .unsupported
        case .graphicsReply, .modeReport, .statusReport, .key, .mouse, .focus, .paste:
            break
        }
        return nil
    }

    /// What the replies so far say about the terminal.
    private var features: TerminalFeatures {
        TerminalFeatures(cellSize: cellSize, modes: InputModes(keyboard: keyboard, mouse: mouse))
    }
}
