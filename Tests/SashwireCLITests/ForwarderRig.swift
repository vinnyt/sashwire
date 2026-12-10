import Foundation
import SashwireCore
import Testing

@testable import SashwireCLI

/// An `InputForwarder` for window 42 fed through a `TerminalInputParser`,
/// as a show feeds it: bytes in, actions out.
struct ForwarderRig {
    static let window: UInt32 = 42

    /// The frame pixel of terminal pixel (400, 250) in `geometry()`.
    static let centre = Point(x: 8, y: 5)

    /// Where the frame is drawn now, passed with every input.
    var pointer: PointerGeometry?

    private var parser = TerminalInputParser()
    private var forwarder: InputForwarder

    init(_ keyboard: KeyboardProtocol = .kitty, pointer: PointerGeometry? = nil) {
        self.forwarder = InputForwarder(windowID: Self.window, keyboard: keyboard)
        self.pointer = pointer
    }

    /// The actions for `bytes`, read in one piece.
    mutating func type(_ bytes: String) -> [ForwardAction] {
        forward(parser.feed(Data(bytes.utf8)))
    }

    /// The actions for what a stall ends: the parser's `flush()`.
    mutating func stall() -> [ForwardAction] {
        forward(parser.flush())
    }

    /// The actions for `inputs`, in order.
    mutating func forward(_ inputs: [TerminalInput]) -> [ForwardAction] {
        var actions: [ForwardAction] = []
        for input in inputs {
            actions += forwarder.forward(input, pointer: pointer)
        }
        return actions
    }

    /// What a fresh forwarder in `keyboard`'s protocol makes of `pieces`.
    static func forwarded(
        _ pieces: [TerminalPiece], _ keyboard: KeyboardProtocol = .kitty
    ) -> [ForwardAction] {
        var rig = ForwarderRig(keyboard)
        var actions: [ForwardAction] = []
        for piece in pieces {
            switch piece {
            case .bytes(let bytes):
                actions += rig.type(bytes)
            case .stall:
                actions += rig.stall()
            }
        }
        return actions
    }

    /// What a fresh forwarder makes of `bytes`, read in one piece.
    static func forwarded(
        _ bytes: String, _ keyboard: KeyboardProtocol = .kitty
    ) -> [ForwardAction] {
        forwarded([.bytes(bytes)], keyboard)
    }

    /// Task 12's geometry: a 16 × 10 frame over 74 × 23 cells of 10 × 20
    /// pixels from column 3, row 1, so the picture is pixels (30, 20) to
    /// (770, 480) and pixel (400, 250) is frame pixel (8, 5). A bigger frame
    /// stands for the same pane after the window was resized.
    static func geometry(frameWidth: Int = 16, frameHeight: Int = 10) throws -> PointerGeometry {
        try #require(
            PointerGeometry(
                placement: Placement(column: 3, row: 1, columns: 74, rows: 23),
                cell: CellSize(width: 10, height: 20), frameWidth: frameWidth,
                frameHeight: frameHeight, encoding: .pixels))
    }

    /// A key down for window 42, sent.
    static func down(
        _ keyCode: UInt16?, _ text: String = "", _ modifiers: Modifiers = []
    ) -> ForwardAction {
        .send(
            .key(
                KeyEvent(
                    windowID: window, keyCode: keyCode, text: text, modifiers: modifiers,
                    phase: .down)))
    }

    /// A key up for window 42, sent; ups carry no text.
    static func up(_ keyCode: UInt16?, _ modifiers: Modifiers = []) -> ForwardAction {
        .send(
            .key(
                KeyEvent(
                    windowID: window, keyCode: keyCode, text: "", modifiers: modifiers,
                    phase: .up)))
    }

    /// A mouse event for window 42 at frame pixel (`x`, `y`), sent;
    /// `isPastEdge` when the pointer was past the picture's edge.
    static func mouse(
        _ action: MouseAction, _ button: MouseButton, at point: Point,
        _ modifiers: Modifiers = [], isPastEdge: Bool = false
    ) -> ForwardAction {
        .send(
            .mouse(
                MouseEvent(
                    windowID: window, x: point.x, y: point.y, button: button, action: action,
                    scrollX: 0, scrollY: 0, modifiers: modifiers, isPastEdge: isPastEdge)))
    }

    /// A scroll for window 42 at frame pixel (`x`, `y`), sent.
    static func scroll(
        at point: Point, x scrollX: Int16 = 0, y scrollY: Int16 = 0,
        _ modifiers: Modifiers = []
    ) -> ForwardAction {
        .send(
            .mouse(
                MouseEvent(
                    windowID: window, x: point.x, y: point.y, button: .noButton,
                    action: .scroll, scrollX: scrollX, scrollY: scrollY, modifiers: modifiers)))
    }
}

/// A piece of what the terminal sends: bytes in one read, or a stall long
/// enough for the parser's timeout.
enum TerminalPiece: Sendable {
    case bytes(String)
    case stall
}
