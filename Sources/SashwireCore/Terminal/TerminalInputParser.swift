import Foundation

/// Reads what a terminal sends. One state machine frames every escape
/// sequence, so replies and input can arrive interleaved in one read. It
/// decodes keys, mouse reports, focus changes, bracketed pastes and the
/// replies the CLI asks for; other bytes are dropped.
///
/// Feed it bytes as they arrive, in pieces of any size: a sequence or a
/// UTF-8 character split across reads decodes as if it came in one. It
/// never holds more than `maxSequenceBytes` of an unfinished sequence;
/// anything longer is dropped up to its terminator. Ctrl-C, CAN and SUB end
/// any sequence past its introducer, so a stray `ESC _` or `ESC P` can't
/// swallow what follows; Ctrl-C then still counts as Ctrl-C. After a lone
/// ESC, Ctrl-C is Ctrl-C too, while CAN and SUB are Ctrl-X and Ctrl-Z with
/// alt.
///
/// In a paste every byte, those three included, is text until the end
/// marker. Its text comes out at the end of each `feed`, holding back only
/// the start of the end marker or of a UTF-8 character.
///
/// When `flushDelay` isn't `nil`, something waits for more bytes. Call
/// `flush()` once that long has passed without any: the person stopped
/// typing, so what waits is ended.
public struct TerminalInputParser: Sendable {
    /// Most bytes of one sequence kept for parsing.
    public static let maxSequenceBytes = 256

    /// How long an open sequence waits for its next byte.
    public static let sequenceTimeout: Duration = .milliseconds(50)

    /// How long an open paste waits for its next byte.
    public static let pasteTimeout: Duration = .seconds(1)

    /// Bytes of the unfinished sequence, or of an open paste, held for
    /// parsing.
    var pendingByteCount: Int {
        body.count + paste.heldByteCount
    }

    private var state = State.ground

    /// The open sequence after its introducer, up to `maxSequenceBytes`.
    private var body: [UInt8] = []

    /// What happens to the open sequence's bytes.
    private var buffering = Buffering.keep

    /// Whether any byte followed the open sequence's introducer, kept or
    /// not. Without one, a timed-out `ESC [` is Alt-[ rather than a broken
    /// sequence.
    private var hasBody = false

    /// Reads the open paste.
    private var paste = PasteReader()

    /// A parser with nothing pending.
    public init() {}

    /// How long to wait for more bytes before calling `flush()`: an open
    /// paste waits `pasteTimeout`, anything else `sequenceTimeout`; `nil`
    /// when nothing waits.
    public var flushDelay: Duration? {
        switch state {
        case .ground:
            nil
        case .paste:
            Self.pasteTimeout
        default:
            Self.sequenceTimeout
        }
    }

    /// What `bytes` hold, in order. An unfinished sequence at the end waits
    /// for the next call.
    public mutating func feed(_ bytes: Data) -> [TerminalInput] {
        var inputs: [TerminalInput] = []
        for byte in bytes {
            step(byte, into: &inputs)
        }
        if state == .paste {
            paste.takeText(into: &inputs)
        }
        return inputs
    }

    /// Ends what waits, as if its time ran out. A lone ESC is Escape, and
    /// ESC plus one introducer (`[`, `O`, `P`, `_` or `]`) is Alt + that
    /// byte; anything longer, or an unfinished UTF-8 character, is dropped.
    /// An open paste emits the text it holds, then ends.
    public mutating func flush() -> [TerminalInput] {
        if state == .paste {
            state = .ground
            return paste.timeOut()
        }
        let key = timedOutKey
        reset()
        return key.map { [.key($0)] } ?? []
    }

    private mutating func step(_ byte: UInt8, into inputs: inout [TerminalInput]) {
        if state.abortBytes.contains(byte) {
            abort(byte, into: &inputs)
            return
        }

        switch state {
        case .ground:
            ground(byte, into: &inputs)
        case .utf8(let length, let modifiers):
            utf8(byte, length: length, modifiers: modifiers, into: &inputs)
        case .escape:
            escape(byte, into: &inputs)
        case .csi:
            controlSequence(byte, into: &inputs)
        case .ss3:
            singleShift(byte, into: &inputs)
        case .string(let kind):
            string(kind, byte)
        case .stringEscape(let kind):
            stringEscape(kind, byte, into: &inputs)
        case .paste:
            if paste.read(byte, into: &inputs) == .ended {
                state = .ground
            }
        }
    }

    /// Ctrl-C, CAN or SUB ends the open sequence. Ctrl-C still counts as
    /// Ctrl-C, without alt even after a lone ESC, so it is never lost; CAN
    /// and SUB end it quietly.
    private mutating func abort(_ byte: UInt8, into inputs: inout [TerminalInput]) {
        reset()
        if byte == Byte.endOfText {
            ground(byte, into: &inputs)
        }
    }

    /// Outside a sequence ESC opens one, a UTF-8 lead byte starts a
    /// character, and any other byte is a key or is dropped. `extra` is alt
    /// for the byte after ESC.
    private mutating func ground(
        _ byte: UInt8, adding extra: KeyModifiers = [], into inputs: inout [TerminalInput]
    ) {
        if byte == Byte.escape {
            state = .escape
            return
        }
        if let length = Self.utf8Length(lead: byte) {
            state = .utf8(length: length, modifiers: extra)
            body.append(byte)
            return
        }
        if let key = Self.key(byte: byte, adding: extra) {
            inputs.append(.key(key))
        }
    }

    /// The next byte of a UTF-8 character. A byte that can't continue it
    /// drops the character and is handled afresh.
    private mutating func utf8(
        _ byte: UInt8, length: Int, modifiers: KeyModifiers, into inputs: inout [TerminalInput]
    ) {
        guard Self.utf8Continuation.contains(byte) else {
            reset()
            ground(byte, into: &inputs)
            return
        }
        body.append(byte)
        guard body.count == length else {
            return
        }
        if let bytes = finish(), let key = Self.key(utf8: bytes, adding: modifiers) {
            inputs.append(.key(key))
        }
    }

    private mutating func escape(_ byte: UInt8, into inputs: inout [TerminalInput]) {
        switch byte {
        case Byte.csiIntroducer:
            state = .csi
        case Byte.ss3Introducer:
            state = .ss3
        case Byte.apcIntroducer:
            state = .string(.apc)
        case Byte.oscIntroducer:
            state = .string(.osc)
        case Byte.dcsIntroducer:
            state = .string(.dcs)
        case Byte.escape:
            // ESC ESC: the first is Escape, the second starts again.
            inputs.append(.key(Self.escapeTap))
        default:
            // Not a sequence: the byte is a key with alt.
            state = .ground
            ground(byte, adding: .alt, into: &inputs)
        }
    }

    private mutating func controlSequence(_ byte: UInt8, into inputs: inout [TerminalInput]) {
        if Byte.sequenceFinal.contains(byte) {
            if let parameters = finish(), let input = Self.input(csi: parameters, final: byte) {
                inputs.append(input)
                // What follows a paste's start is text.
                if input == .paste(.started) {
                    state = .paste
                }
            }
            return
        }
        if Byte.csiParameter.contains(byte) {
            collect(byte)
            return
        }
        // Can't be part of a CSI: drop the sequence and handle the byte
        // afresh.
        reset()
        ground(byte, into: &inputs)
    }

    /// SS3 ends at its first byte, which may name a key. A byte that can't
    /// end it is handled afresh.
    private mutating func singleShift(_ byte: UInt8, into inputs: inout [TerminalInput]) {
        reset()
        guard Byte.sequenceFinal.contains(byte) else {
            ground(byte, into: &inputs)
            return
        }
        if let key = Self.key(ss3: byte) {
            inputs.append(.key(key))
        }
    }

    private mutating func string(_ kind: StringKind, _ byte: UInt8) {
        if byte == Byte.escape {
            state = .stringEscape(kind)
            return
        }
        if kind == .osc, byte == Byte.bell {
            reset()
            return
        }
        // Only APC replies are read; OSC and DCS are skipped unbuffered.
        if kind == .apc {
            collect(byte)
        } else {
            hasBody = true
        }
    }

    private mutating func stringEscape(
        _ kind: StringKind, _ byte: UInt8, into inputs: inout [TerminalInput]
    ) {
        guard byte == Byte.stringTerminatorFinal else {
            // ESC that isn't ST starts a new sequence.
            reset()
            state = .escape
            escape(byte, into: &inputs)
            return
        }
        let kept = finish()
        guard kind == .apc, let kept, let input = Self.graphicsReply(kept) else {
            return
        }
        inputs.append(input)
    }

    /// Keeps `byte` while the sequence fits; past the limit, drops what was
    /// kept and the rest of the sequence.
    private mutating func collect(_ byte: UInt8) {
        hasBody = true
        guard buffering == .keep else {
            return
        }
        guard body.count < Self.maxSequenceBytes else {
            buffering = .discard
            body.removeAll()
            return
        }
        body.append(byte)
    }

    /// The finished sequence's bytes, or `nil` if it was too long; the
    /// parser is back in ground state.
    private mutating func finish() -> [UInt8]? {
        let kept = buffering == .keep ? body : nil
        reset()
        return kept
    }

    private mutating func reset() {
        state = .ground
        body.removeAll(keepingCapacity: true)
        buffering = .keep
        hasBody = false
    }

    /// What the open sequence means once its time runs out, if anything.
    private var timedOutKey: KeyPress? {
        switch state {
        case .escape:
            return Self.escapeTap
        case .ss3:
            return Self.key(byte: Byte.ss3Introducer, adding: .alt)
        case .csi where !hasBody:
            return Self.key(byte: Byte.csiIntroducer, adding: .alt)
        case .string(let kind) where !hasBody:
            return Self.key(byte: kind.introducer, adding: .alt)
        default:
            return nil
        }
    }

    /// The reply, mouse report, focus change, paste start or key a
    /// finished CSI holds, if any.
    private static func input(csi parameters: [UInt8], final: UInt8) -> TerminalInput? {
        reply(csi: parameters, final: final) ?? mouse(csi: parameters, final: final)
            ?? focus(csi: parameters, final: final) ?? pasteStart(csi: parameters, final: final)
            ?? key(csi: parameters, final: final).map(TerminalInput.key)
    }
}

// The parser's private states. In this file, so they stay private.
extension TerminalInputParser {
    /// Where the parser is in the byte stream.
    private enum State: Equatable {
        case ground
        /// The first bytes of a UTF-8 character `length` bytes long, held in
        /// `body`. `modifiers` is alt after ESC.
        case utf8(length: Int, modifiers: KeyModifiers)
        case escape
        case csi
        /// `ESC O`, waiting for its one final byte.
        case ss3
        case string(StringKind)
        /// ESC inside a string: `\` ends it, anything else abandons it.
        case stringEscape(StringKind)
        /// Inside a bracketed paste, read by `paste`.
        case paste

        /// The bytes that end what is open. Ctrl-C, CAN and SUB end a
        /// sequence past its introducer. After a lone ESC only Ctrl-C does,
        /// so ESC CAN and ESC SUB are keys. An unfinished UTF-8 character
        /// isn't a sequence, and a paste takes every byte as text.
        var abortBytes: [UInt8] {
            switch self {
            case .ground, .utf8, .paste:
                []
            case .escape:
                [Byte.endOfText]
            case .csi, .ss3, .string, .stringEscape:
                Byte.aborts
            }
        }
    }

    /// Control strings, which end with ST (`ESC \`); OSC also with BEL.
    private enum StringKind: Equatable {
        case apc
        case osc
        case dcs

        /// The byte after ESC that opens the string.
        var introducer: UInt8 {
            switch self {
            case .apc:
                Byte.apcIntroducer
            case .osc:
                Byte.oscIntroducer
            case .dcs:
                Byte.dcsIntroducer
            }
        }
    }

    /// Whether the open sequence still fits `maxSequenceBytes`.
    private enum Buffering {
        /// Keep bytes for parsing.
        case keep
        /// The sequence was too long: drop it up to its terminator.
        case discard
    }
}
