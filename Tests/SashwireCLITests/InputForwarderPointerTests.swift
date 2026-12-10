import SashwireCore
import Testing

@testable import SashwireCLI

// Mouse reports over `ForwarderRig.geometry()`, in Kitty mode. Positions
// differ from the captures' (ghostty-1.4.0-macos-mouse.tsv) so they land on
// round frame pixels; the codes are the captures'.
@Suite("Input forwarder: pointer", .timeLimit(.minutes(1)))
struct InputForwarderPointerTests {
    private typealias Rig = ForwarderRig

    // Terminal pixel (1000, 600), past the picture's bottom-right corner,
    // clamped to its last pixel.
    private static let corner = Point(x: 739.0 / 740.0 * 16.0, y: 459.0 / 460.0 * 10.0)

    private static func rig() throws -> ForwarderRig {
        Rig(pointer: try Rig.geometry())
    }

    @Test("a click inside the picture is a down and an up at its frame pixel")
    func clickInside() throws {
        var rig = try Self.rig()

        // ghostty-1.4.0-macos-mouse.tsv "left click".
        let actions = rig.type("\u{1B}[<0;400;250M\u{1B}[<0;400;250m")

        #expect(
            actions == [
                .send(
                    .mouse(
                        MouseEvent(
                            windowID: 42, x: 8, y: 5, button: .left, action: .down, scrollX: 0,
                            scrollY: 0, modifiers: []))),
                Rig.mouse(.up, .left, at: Rig.centre),
            ])
    }

    @Test(
        "each button is its Mac button",
        arguments: [
            ("\u{1B}[<0;400;250M", MouseButton.left),
            ("\u{1B}[<1;400;250M", .middle),
            // ghostty-1.4.0-macos-mouse.tsv "right click".
            ("\u{1B}[<2;400;250M", .right),
        ]
    )
    func buttonsMapped(bytes: String, button: MouseButton) throws {
        var rig = try Self.rig()

        #expect(rig.type(bytes) == [Rig.mouse(.down, button, at: Rig.centre)])
    }

    @Test("a press outside the picture is dropped, and so is its release")
    func pressOutsideDropsRelease() throws {
        var rig = try Self.rig()

        // (10, 10) is on the title row.
        #expect(rig.type("\u{1B}[<0;10;10M\u{1B}[<0;400;250m") == [])
    }

    // CAS-110 review 2, Important 2: the app treats a point so marked as
    // one nothing may take, so a release past a menu at the picture's edge
    // picks none of its items.
    @Test("the release of a button sent down is clamped to the picture's edge, marked past it")
    func releaseOutsideClamped() throws {
        var rig = try Self.rig()
        _ = rig.type("\u{1B}[<0;400;250M")

        #expect(
            rig.type("\u{1B}[<0;1000;600m") == [
                Rig.mouse(.up, .left, at: Self.corner, isPastEdge: true)
            ])
    }

    /// Why a report can't be mapped to a frame pixel.
    enum Unmappable: CaseIterable {
        /// No geometry is passed: no frame is drawn.
        case noGeometry

        /// The placement has no columns, so the picture has no pixels and
        /// even the edge clamp finds none.
        case emptyPicture

        func geometry() throws -> PointerGeometry? {
            switch self {
            case .noGeometry:
                return nil
            case .emptyPicture:
                let geometry: PointerGeometry = try #require(
                    PointerGeometry(
                        placement: Placement(column: 3, row: 1, columns: 0, rows: 23),
                        cell: CellSize(width: 10, height: 20), frameWidth: 16, frameHeight: 10,
                        encoding: .pixels))
                return geometry
            }
        }
    }

    @Test(
        "a held button's release that can't be mapped is sent where the button last was",
        arguments: Unmappable.allCases
    )
    func unmappableReleaseSent(unmappable: Unmappable) throws {
        var rig = try Self.rig()
        _ = rig.type("\u{1B}[<0;400;250M")

        rig.pointer = try unmappable.geometry()

        #expect(rig.type("\u{1B}[<0;400;250m") == [Rig.mouse(.up, .left, at: Rig.centre)])
        #expect(rig.type("\u{1B}[O") == [])
    }

    @Test("a drag is sent only for a button sent down, clamped to the edge")
    func dragNeedsHeldButton() throws {
        var rig = try Self.rig()

        // ghostty-1.4.0-macos-mouse.tsv "drag starts": motion with left held.
        #expect(rig.type("\u{1B}[<32;400;250M") == [])
        _ = rig.type("\u{1B}[<0;400;250M")
        #expect(
            rig.type("\u{1B}[<32;400;250M\u{1B}[<32;1000;600M") == [
                Rig.mouse(.drag, .left, at: Rig.centre),
                Rig.mouse(.drag, .left, at: Self.corner, isPastEdge: true),
            ])
    }

    @Test("focus lost releases a dragged button where its drag last was, marked as it was")
    func focusLostAfterDrag() throws {
        var rig = try Self.rig()
        _ = rig.type("\u{1B}[<0;400;250M\u{1B}[<32;1000;600M")

        #expect(
            rig.type("\u{1B}[O") == [Rig.mouse(.up, .left, at: Self.corner, isPastEdge: true)])
    }

    @Test("a release that can't be mapped goes where the drag last went, marked as it was")
    func unmappableReleaseAfterEdge() throws {
        var rig = try Self.rig()
        _ = rig.type("\u{1B}[<0;400;250M\u{1B}[<32;1000;600M")

        rig.pointer = nil

        #expect(
            rig.type("\u{1B}[<0;400;250m") == [
                Rig.mouse(.up, .left, at: Self.corner, isPastEdge: true)
            ])
    }

    @Test("a drag back inside the picture is not marked")
    func dragBackInside() throws {
        var rig = try Self.rig()
        _ = rig.type("\u{1B}[<0;400;250M\u{1B}[<32;1000;600M")

        #expect(rig.type("\u{1B}[<32;400;250M") == [Rig.mouse(.drag, .left, at: Rig.centre)])
        #expect(rig.type("\u{1B}[<0;400;250m") == [Rig.mouse(.up, .left, at: Rig.centre)])
    }

    @Test("a second press of a held button moves it, and it is released once")
    func pressAgainWhileHeld() throws {
        var rig = try Self.rig()
        _ = rig.type("\u{1B}[<0;400;250M")

        // (30, 20) is the picture's first pixel.
        #expect(rig.type("\u{1B}[<0;30;20M") == [Rig.mouse(.down, .left, at: Point(x: 0, y: 0))])
        #expect(rig.type("\u{1B}[O") == [Rig.mouse(.up, .left, at: Point(x: 0, y: 0))])
    }

    @Test("motion without a button is a move, inside the picture only")
    func moveInsideOnly() throws {
        var rig = try Self.rig()

        #expect(rig.type("\u{1B}[<35;400;250M") == [Rig.mouse(.move, .noButton, at: Rig.centre)])
        #expect(rig.type("\u{1B}[<35;10;10M") == [])
    }

    @Test(
        "a wheel step is one line, with CGEvent's signs",
        arguments: [
            // ghostty-1.4.0-macos-mouse.tsv "wheel up", "wheel down", "wheel left"
            // and "wheel right".
            ("\u{1B}[<64;400;250M", (Int16(0), Int16(1))),
            ("\u{1B}[<65;400;250M", (0, -1)),
            ("\u{1B}[<66;400;250M", (1, 0)),
            ("\u{1B}[<67;400;250M", (-1, 0)),
        ] as [(String, (Int16, Int16))]
    )
    func wheelSigns(bytes: String, steps: (x: Int16, y: Int16)) throws {
        var rig = try Self.rig()

        #expect(rig.type(bytes) == [Rig.scroll(at: Rig.centre, x: steps.x, y: steps.y)])
    }

    @Test("a wheel step outside the picture is dropped")
    func wheelOutsideDropped() throws {
        var rig = try Self.rig()

        #expect(rig.type("\u{1B}[<65;29;250M") == [])
    }

    @Test(
        "a report's modifiers become Mac modifiers",
        arguments: [
            // ghostty-1.4.0-macos-mouse.tsv "option+click".
            ("\u{1B}[<8;400;250M", Modifiers.option),
            // ghostty-1.4.0-macos-mouse.tsv "ctrl+click".
            ("\u{1B}[<16;400;250M", .control),
            ("\u{1B}[<4;400;250M", .shift),
        ]
    )
    func optionClick(bytes: String, modifiers: Modifiers) throws {
        var rig = try Self.rig()

        #expect(rig.type(bytes) == [Rig.mouse(.down, .left, at: Rig.centre, modifiers)])
    }

    @Test("a click while Cmd is held has Command; once Cmd is up it hasn't")
    func cmdHeldClick() throws {
        var rig = try Self.rig()

        // ghostty-1.4.0-macos-mouse.tsv "cmd held, then a click: SGR has no super bit".
        #expect(
            rig.type("\u{1B}[57444;9u\u{1B}[<0;400;250M") == [
                Rig.mouse(.down, .left, at: Rig.centre, .command)
            ])
        // ghostty-1.4.0-macos-kitty.tsv "cmd down, up": release mod:super.
        #expect(
            rig.type("\u{1B}[57444;1:3u\u{1B}[<0;400;250m\u{1B}[<0;400;250M") == [
                Rig.mouse(.up, .left, at: Rig.centre), Rig.mouse(.down, .left, at: Rig.centre),
            ])
    }

    @Test(
        "a keybind tap leaves the modifiers held as they were",
        arguments: [
            // ghostty-1.4.0-macos-kitty.tsv "cmd+left through Ghostty's keybind,
            // then left up", up to its tap.
            ("\u{1B}[57444;9u\u{1}", Modifiers.command),
            // Opt-Left's bytes while Cmd is held.
            ("\u{1B}[57444;9u\u{1B}b", .command),
            // 0x01 from a person's own Ghostty binding, with no Cmd held.
            ("\u{1}", []),
        ] as [(String, Modifiers)]
    )
    func keybindKeepsCommand(bytes: String, modifiers: Modifiers) throws {
        var rig = try Self.rig()
        _ = rig.type(bytes)

        #expect(
            rig.type("\u{1B}[<0;400;250M") == [Rig.mouse(.down, .left, at: Rig.centre, modifiers)])
    }

    @Test("a dropped tap doesn't change the modifiers held")
    func droppedTapKeepsCommand() throws {
        var rig = try Self.rig()
        _ = rig.type("\u{1B}[57444;9u0")

        #expect(
            rig.type("\u{1B}[<0;400;250M") == [Rig.mouse(.down, .left, at: Rig.centre, .command)])
    }

    @Test("focus lost forgets that Cmd was held")
    func focusLostForgetsCommand() throws {
        var rig = try Self.rig()
        _ = rig.type("\u{1B}[57444;9u\u{1B}[O")

        #expect(rig.type("\u{1B}[<0;400;250M") == [Rig.mouse(.down, .left, at: Rig.centre)])
    }

    @Test("without a drawn frame, a press, a move and a wheel step send nothing")
    func noGeometryNoMouse() {
        var rig = Rig()

        #expect(rig.type("\u{1B}[<0;400;250M\u{1B}[<35;400;250M\u{1B}[<65;400;250M") == [])
    }

    @Test("each report is mapped with the geometry passed with it, as after a resize")
    func geometryPerCall() throws {
        var rig = try Self.rig()
        _ = rig.type("\u{1B}[<0;400;250M")

        rig.pointer = try Rig.geometry(frameWidth: 32, frameHeight: 20)

        #expect(rig.type("\u{1B}[<0;400;250m") == [Rig.mouse(.up, .left, at: Point(x: 16, y: 10))])
    }
}
