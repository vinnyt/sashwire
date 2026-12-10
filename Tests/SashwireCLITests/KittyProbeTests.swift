import SashwireCore
import Testing

@testable import SashwireCLI

@Suite("Kitty graphics probe")
struct KittyProbeTests {
    // The terminal accepting the probe's query.
    private static let ok = TerminalInput.graphicsReply(imageID: 31, message: "OK")

    // Legacy keys with cell mouse reports, and Kitty keys with pixel ones.
    private static let legacy = InputModes(keyboard: .legacy, mouse: .cells)
    private static let kitty = InputModes(keyboard: .kitty, mouse: .pixels)

    // What a new probe returns for each of `inputs`, in order.
    private static func results(
        _ inputs: [TerminalInput], cellSize: CellSizeQuery = .skip
    ) -> [ProbeResult?] {
        var probe = KittyProbe(cellSize: cellSize)
        return inputs.map { probe.handle($0) }
    }

    // Kitty graphics with `modes`, and the cell size reported, if any.
    private static func supported(
        _ modes: InputModes = legacy, cellSize: CellSize? = nil
    ) -> ProbeResult {
        .supported(TerminalFeatures(cellSize: cellSize, modes: modes))
    }

    @Test("without the cell size, the query asks for graphics, keyboard flags, mode 1016, then DA1")
    func queryWithoutCellSize() {
        #expect(
            KittyProbe(cellSize: .skip).query
                == KittyGraphics.query + "\u{1B}[?u\u{1B}[?1016$p\u{1B}[c")
    }

    @Test("asking for the cell size puts its query right after the graphics query")
    func queryWithCellSize() {
        #expect(
            KittyProbe(cellSize: .ask).query
                == KittyGraphics.query + "\u{1B}[16t\u{1B}[?u\u{1B}[?1016$p\u{1B}[c")
    }

    @Test("an OK for the probe, then DA1, means supported, with legacy keys and cells")
    func supported() {
        #expect(Self.results([Self.ok, .deviceAttributes]) == [nil, Self.supported()])
    }

    @Test("DA1 without a graphics reply means unsupported")
    func noGraphicsReply() {
        #expect(Self.results([.deviceAttributes]) == [.unsupported])
    }

    @Test("an error reply to the probe, then DA1, means unsupported")
    func errorReply() {
        let error = TerminalInput.graphicsReply(imageID: 31, message: "ENOENT:no such image")

        #expect(Self.results([error, .deviceAttributes]) == [nil, .unsupported])
    }

    @Test("a reply for another image is ignored")
    func otherImageIgnored() {
        let other = TerminalInput.graphicsReply(imageID: 7, message: "OK")

        #expect(Self.results([other, .deviceAttributes]) == [nil, .unsupported])
    }

    @Test("a cell size reply before DA1 comes with the result")
    func cellSizeReported() {
        let inputs: [TerminalInput] = [
            Self.ok, .cellSize(width: 10, height: 20), .deviceAttributes,
        ]

        #expect(
            Self.results(inputs, cellSize: .ask)
                == [nil, nil, Self.supported(cellSize: CellSize(width: 10, height: 20))])
    }

    @Test("keyboard flags and mode 1016 reset mean Kitty keys and pixel mouse reports")
    func kittyKeysAndPixels() {
        let inputs: [TerminalInput] = [
            Self.ok, .keyboardFlags(31), .modeReport(mode: 1016, setting: .reset),
            .deviceAttributes,
        ]

        #expect(Self.results(inputs) == [nil, nil, nil, Self.supported(Self.kitty)])
    }

    @Test(
        "mode 1016 set, reset or permanently set means pixels; otherwise cells",
        arguments: [
            (ModeSetting.set, MouseEncoding.pixels),
            (.reset, .pixels),
            (.permanentlySet, .pixels),
            (.notRecognized, .cells),
            (.permanentlyReset, .cells),
        ] as [(ModeSetting, MouseEncoding)]
    )
    func pixelSettings(setting: ModeSetting, mouse: MouseEncoding) {
        let inputs: [TerminalInput] = [
            Self.ok, .modeReport(mode: 1016, setting: setting), .deviceAttributes,
        ]
        let modes = InputModes(keyboard: .legacy, mouse: mouse)

        #expect(Self.results(inputs).last == Self.supported(modes))
    }

    @Test("a report for another mode doesn't mean pixels")
    func otherModeIgnored() {
        let inputs: [TerminalInput] = [
            Self.ok, .modeReport(mode: 1006, setting: .set), .deviceAttributes,
        ]

        #expect(Self.results(inputs).last == Self.supported())
    }

    @Test("a key doesn't end the probe")
    func keyIgnored() {
        let key = KeyPress(key: .character("q"), modifiers: [], action: .tap, text: "q")

        #expect(Self.results([.key(key)]) == [nil])
    }

    @Test("the probe waits 2 seconds")
    func timeout() {
        #expect(KittyProbe.timeout == .seconds(2))
    }
}
