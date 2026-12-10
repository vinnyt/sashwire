import Foundation
import Testing

@testable import SashwireCore

// Fixed-seed random pastes whose text holds the end marker, then random
// input of every kind as the rest of their text: a terminal that lets the
// marker through sends that. Fed in random pieces, each read within the
// guard's window of the one before, so the run outlasts the window, and
// flushed as ShowFlow flushes, for the window or a menu at random. Behind
// the paste's end exactly what a paste could type comes out. A failure
// names the seed that replays its case.
@Suite("Paste guard fuzzing", .timeLimit(.minutes(1)))
struct PasteGuardFuzzTests {
    @Test("input behind a paste's end while reads keep coming is what a paste could type")
    func injectedInput() {
        var seeds = InputRandom(seed: injectionSeed)
        var shouldDrop = 0
        var shouldPass = 0
        for _ in 0..<caseCount {
            let seed = seeds.seed()
            var random = InputRandom(seed: seed)
            let reader = random.element([PasteGuard.Reader.window, .menu])
            let run = GuardedRun(feeding: random.injectedPaste(), for: reader, with: &random)
            let note = seedNote(seed)

            let passedBehind = Array(run.passed.drop { $0 != .paste(.ended) })
            let parsedBehind = run.parsed.drop { $0 != .paste(.ended) }
            let typable = parsedBehind.filter { pasteCouldType($0, for: reader) }
            #expect(
                passedBehind == typable,
                "\(note): \(InputNotation.describe(passedBehind)), not \(InputNotation.describe(typable))"
            )

            shouldDrop += parsedBehind.count { !pasteCouldType($0, for: reader) }
            shouldPass += typable.count { if case .key = $0 { true } else { false } }
        }

        // Unless the rest holds input to drop, and keys that pass, the
        // check sees too little of the guard.
        #expect(shouldDrop > 0)
        #expect(shouldPass > 0)
    }
}

// Base seed. Each case draws its own seed from it.
private let injectionSeed: UInt64 = 0xCA5_0099_0101

// Cases, as many as the parser fuzz suite's streams.
private let caseCount = 1_000

/// Whether `input` may come out for `reader` behind a paste's end while
/// guarding: anything but the mouse and keys; a key without Option,
/// Control, Command, Hyper or Meta that types text (a character, with or
/// without Shift), or lets go of a key; for the window, Return or Tab
/// without Shift too. In the tests' own code, from the rule as
/// documented.
private func pasteCouldType(_ input: TerminalInput, for reader: PasteGuard.Reader) -> Bool {
    switch input {
    case .mouse:
        return false
    case .key(let press):
        let held = press.modifiers.subtracting([.capsLock, .numLock])
        guard held.subtracting(.shift).isEmpty else {
            return false
        }
        if press.action == .release {
            return true
        }
        switch press.key {
        case .character:
            return true
        case .named(.enter), .named(.tab):
            return reader == .window && held.isEmpty
        default:
            return false
        }
    default:
        return true
    }
}

/// What a parser made of input fed in pieces, each read within the guard's
/// window of the read before, then flushed if it waits, as ShowFlow does
/// once `flushDelay` has passed; and what of it passed the guard for
/// `reader`.
private struct GuardedRun {
    var parsed: [TerminalInput] = []
    var passed: [TerminalInput] = []

    init(feeding bytes: [UInt8], for reader: PasteGuard.Reader, with random: inout InputRandom) {
        var parser = TerminalInputParser()
        var pasteGuard = PasteGuard()
        let longestGap = Int((PasteGuard.window - .microseconds(1)) / .microseconds(1))
        var time = Duration.zero
        for cut in random.pieces(of: bytes.count) {
            let inputs = parser.feed(Data(bytes[cut]))
            parsed += inputs
            passed += pasteGuard.read(inputs, at: time, for: reader)
            time += .microseconds(random.int(in: 0...longestGap))
        }
        if parser.flushDelay != nil {
            let inputs = parser.flush()
            parsed += inputs
            passed += pasteGuard.flushed(inputs, for: reader)
        }
    }
}

extension InputRandom {
    // A paste of typed characters whose text holds the end marker, then
    // input of every kind, and half the time the terminal's own end
    // marker, which closes no paste.
    fileprivate mutating func injectedPaste() -> [UInt8] {
        var bytes = Self.csi("200~")
        for _ in 0..<int(in: 0...4) {
            bytes += typed().bytes
        }
        bytes += Self.csi("201~")
        for _ in 0..<int(in: 1...6) {
            bytes += element(InputKind.all).make(&self).bytes
        }
        if chance(50) {
            bytes += Self.csi("201~")
        }
        return bytes
    }
}
