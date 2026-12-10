// Decoding the replies the CLI asks for: graphics, DA1, cell size, Kitty
// keyboard flags, DECRPM and the status report. Anything else is dropped.
extension TerminalInputParser {
    /// Ends a device attributes reply.
    private static let deviceAttributesFinal = UInt8(ascii: "c")

    /// Ends a window report, such as the cell size.
    private static let windowReportFinal = UInt8(ascii: "t")

    /// Ends a status report, `CSI 0 n`.
    private static let statusReportFinal = UInt8(ascii: "n")

    /// A status report's only field: the terminal is working.
    private static let statusReady = Array("0".utf8)

    /// Ends a DECRPM reply, after the `$` intermediate.
    private static let modeReportFinal = UInt8(ascii: "y")
    private static let modeReportIntermediate = UInt8(ascii: "$")

    /// The first field of a cell size reply, `CSI 6 ; height ; width t`.
    private static let cellSizeReport = 6

    /// Fields in a cell size reply: report, height, width.
    private static let cellSizeFields = 3

    /// Cell sides accepted from a cell size reply, in pixels. Real cells
    /// are tens of pixels; this leaves room for huge fonts and rejects
    /// garbage.
    private static let cellPixels = 1...1024

    /// Fields in a DECRPM reply: mode, setting.
    private static let modeReportFields = 2

    /// Starts a Kitty graphics APC.
    private static let graphicsMarker = UInt8(ascii: "G")

    /// The image id key in a graphics reply's control data.
    private static let imageIDKey = Array("i=".utf8)

    /// The reply in a CSI with `parameters` (and intermediates) and
    /// `final`, if it is one the CLI asks for.
    static func reply(csi parameters: [UInt8], final: UInt8) -> TerminalInput? {
        switch final {
        case deviceAttributesFinal:
            return deviceAttributes(parameters)
        case windowReportFinal:
            return cellSize(parameters)
        case Byte.kittyKeyFinal:
            return keyboardFlags(parameters)
        case modeReportFinal:
            return modeReport(parameters)
        case statusReportFinal:
            return parameters == statusReady ? .statusReport : nil
        default:
            return nil
        }
    }

    /// An APC `G <keys> ; <message>` whose keys hold a valid image id.
    static func graphicsReply(_ body: [UInt8]) -> TerminalInput? {
        guard body.first == graphicsMarker,
            let separator = body.firstIndex(of: Byte.semicolon),
            let imageID = imageID(in: body.dropFirst()[..<separator])
        else {
            return nil
        }
        let message = body[(separator + 1)...].filter { Byte.printable.contains($0) }
        return .graphicsReply(imageID: imageID, message: ascii(message))
    }

    /// DA1 is `?` then numbers separated by `;`. DA2 (`>`) doesn't count.
    private static func deviceAttributes(_ parameters: [UInt8]) -> TerminalInput? {
        guard parameters.first == Byte.privateMarker,
            parameters.dropFirst().allSatisfy({
                Byte.digits.contains($0) || $0 == Byte.semicolon
            })
        else {
            return nil
        }
        return .deviceAttributes
    }

    /// `6 ; height ; width`, each side in `cellPixels`.
    private static func cellSize(_ parameters: [UInt8]) -> TerminalInput? {
        let fields = parameters.split(separator: Byte.semicolon, omittingEmptySubsequences: false)
        guard fields.count == cellSizeFields, decimal(fields[0]) == cellSizeReport,
            let height = decimal(fields[1]), let width = decimal(fields[2]),
            cellPixels.contains(height), cellPixels.contains(width)
        else {
            return nil
        }
        return .cellSize(width: width, height: height)
    }

    /// `? flags`, the answer to `CSI ? u`.
    private static func keyboardFlags(_ parameters: [UInt8]) -> TerminalInput? {
        guard parameters.first == Byte.privateMarker,
            let flags = decimal(parameters.dropFirst())
        else {
            return nil
        }
        return .keyboardFlags(flags)
    }

    /// `? mode ; setting $`, the answer to `CSI ? mode $ p`.
    private static func modeReport(_ parameters: [UInt8]) -> TerminalInput? {
        guard parameters.first == Byte.privateMarker,
            parameters.last == modeReportIntermediate
        else {
            return nil
        }
        let fields = parameters.dropFirst().dropLast()
            .split(separator: Byte.semicolon, omittingEmptySubsequences: false)
        guard fields.count == modeReportFields, let mode = decimal(fields[0]),
            let value = decimal(fields[1]), let setting = ModeSetting(rawValue: value)
        else {
            return nil
        }
        return .modeReport(mode: mode, setting: setting)
    }

    /// The first `i` key's value, if it is 1 to 999,999,999: 0 isn't an
    /// image id, and numbers have at most 9 digits. `UInt32(exactly:)`
    /// can't fail for those; it stays so a longer digit limit can't trap.
    private static func imageID(in keys: ArraySlice<UInt8>) -> UInt32? {
        let pairs = keys.split(separator: Byte.comma)
        guard let pair = pairs.first(where: { $0.starts(with: imageIDKey) }),
            let value = decimal(pair.dropFirst(imageIDKey.count)),
            let id = UInt32(exactly: value), id != 0
        else {
            return nil
        }
        return id
    }

    /// `bytes`, already checked to be ASCII, as text.
    private static func ascii(_ bytes: some Sequence<UInt8>) -> String {
        String(bytes.map { Character(Unicode.Scalar($0)) })
    }
}
