import Foundation
import Testing

@testable import SashwireCore

// Fixed-seed random input for the terminal input parser: valid input of
// every kind, the same changed at random, and streams of both with noise,
// each fed whole and in random pieces, with pauses at the same points.
// Every event must be valid, and the parser must hold no more than its
// limit, and nothing unless it waits. A failure names the seed that
// replays its case.
@Suite("Terminal input fuzzing", .timeLimit(.minutes(1)))
struct TerminalInputFuzzTests {
    @Test("random valid input parses to the events it was made from", arguments: InputKind.all)
    func validInput(kind: InputKind) {
        var seeds = InputRandom(seed: validSeed ^ kind.salt)
        for _ in 0..<caseCount {
            let seed = seeds.seed()
            var random = InputRandom(seed: seed)
            let input = kind.make(&random)
            let note = seedNote(seed)
            let count = input.bytes.count
            let whole = ParseRun(feeding: [input.bytes], in: [[0..<count]], note: note)
            let pieces = [random.pieces(of: count)]
            let pieced = ParseRun(feeding: [input.bytes], in: pieces, note: note)

            // Only input that ends at its timeout waits for more.
            let waits = input.needsFlush ? TerminalInputParser.sequenceTimeout : nil
            let expected = ParseRun(events: ParseRun.merged(input.events), delays: [waits])
            #expect(whole == expected, "\(note): \(InputNotation.describe(whole.events))")
            #expect(pieced == whole, "\(note)")
        }
    }

    @Test("mutated valid input parses alike whole or in pieces", arguments: InputKind.all)
    func mutatedInput(kind: InputKind) {
        var seeds = InputRandom(seed: mutationSeed ^ kind.salt)
        var changedEvents = 0
        for _ in 0..<caseCount {
            let seed = seeds.seed()
            var random = InputRandom(seed: seed)
            let input = kind.make(&random)
            let mutant = random.mutatedInput(input.bytes)
            let note = seedNote(seed)
            let whole = ParseRun(feeding: [mutant], in: [[0..<mutant.count]], note: note)
            let pieces = [random.pieces(of: mutant.count)]
            let pieced = ParseRun(feeding: [mutant], in: pieces, note: note)
            #expect(pieced == whole, "\(note)")
            if !whole.events.isEmpty && whole.events != ParseRun.merged(input.events) {
                changedEvents += 1
            }
        }

        // Some mutants must give events other than their original's, or
        // the checks only ever see what valid input gives.
        #expect(changedEvents > 0)
    }

    @Test("a random stream parses alike whole or in pieces, with pauses between bursts")
    func randomStreams() {
        var seeds = InputRandom(seed: streamSeed)
        var kinds = Set<String>()
        for _ in 0..<streamCount {
            let seed = seeds.seed()
            var random = InputRandom(seed: seed)
            let bursts = random.array(1...4) { $0.burst() }
            let note = seedNote(seed)
            let whole = ParseRun(feeding: bursts, in: bursts.map { [0..<$0.count] }, note: note)
            let pieces = bursts.map { random.pieces(of: $0.count) }
            let pieced = ParseRun(feeding: bursts, in: pieces, note: note)
            #expect(pieced == whole, "\(note)")

            // Naming kinds is slow; stop once every kind is seen.
            if kinds.count < ParseRun.allKinds.count {
                kinds.formUnion(whole.kinds)
            }
        }

        // Unless every kind of event comes out, the streams reach too
        // little of the parser to test it.
        let missing = ParseRun.allKinds.subtracting(kinds).sorted()
        #expect(kinds == ParseRun.allKinds, "never produced: \(missing)")
    }
}

// Base seeds. Each case draws its own seed from one of these.
private let validSeed: UInt64 = 0xCA5_0044_0101
private let mutationSeed: UInt64 = 0xCA5_0044_0102
private let streamSeed: UInt64 = 0xCA5_0044_0103

// Cases per kind of input, and streams.
private let caseCount = 200
private let streamCount = 1_000

extension InputRandom {
    // Bytes read before a pause: one to four segments, each noise, valid
    // input or changed valid input. Input that ends only at its timeout
    // ends the burst, since more bytes would change what it is.
    fileprivate mutating func burst() -> [UInt8] {
        var bytes: [UInt8] = []
        for _ in 0..<int(in: 1...4) {
            if chance(33) {
                bytes += noise()
                continue
            }

            let input = element(InputKind.all).make(&self)
            if chance(50) {
                bytes += mutatedInput(input.bytes)
                continue
            }

            bytes += input.bytes
            if input.needsFlush {
                return bytes
            }
        }
        return bytes
    }
}
