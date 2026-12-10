import Foundation

// Random draws from a fixed seed, for the fuzz suites: every run makes
// the same ones. Integers lean to their edges, where parsers break. Each
// suite has its own generator type (`WireRandom`, `InputRandom`) whose
// makers stay in its folder; the draws they share are here. A failing
// case prints its seed (`seedNote`): the generator made with that seed
// replays it alone.
protocol SeededRandom: RandomNumberGenerator {}

extension SeededRandom {
    // A seed for one case, drawn from this generator.
    mutating func seed() -> UInt64 {
        next()
    }

    mutating func int(in range: ClosedRange<Int>) -> Int {
        Int.random(in: range, using: &self)
    }

    // True about `percent` times in 100.
    mutating func chance(_ percent: Int) -> Bool {
        int(in: 1...100) <= percent
    }

    // One of `elements`, which must not be empty.
    mutating func element<Element>(_ elements: [Element]) -> Element {
        elements[Int.random(in: elements.indices, using: &self)]
    }

    // Any value; one time in four its min, max, 0 or 1.
    mutating func integer<Integer: FixedWidthInteger>() -> Integer {
        guard chance(75) else {
            return element([Integer.min, Integer.max, 0, 1])
        }

        return Integer.random(in: Integer.min...Integer.max, using: &self)
    }

    // Eight bytes from each draw, so large frames fill quickly.
    mutating func bytes(_ count: Int) -> Data {
        var data = Data(capacity: count)
        while data.count < count {
            var word = next()
            for _ in 0..<min(8, count - data.count) {
                data.append(UInt8(truncatingIfNeeded: word))
                word >>= UInt8.bitWidth
            }
        }
        return data
    }

    // `make`'s values, as many as a number drawn from `counts`.
    mutating func array<Element>(
        _ counts: ClosedRange<Int>,
        _ make: (inout Self) -> Element
    ) -> [Element] {
        var elements: [Element] = []
        for _ in 0..<int(in: counts) {
            elements.append(make(&self))
        }
        return elements
    }

    // A `count`-byte stream cut into pieces as reads might deliver it: 1
    // to 8 bytes, or up to a 32nd of a large stream, so a stream of tens
    // of KiB isn't fed a few bytes at a time.
    mutating func pieces(of count: Int) -> [Range<Int>] {
        let largest = max(8, count / 32)
        var pieces: [Range<Int>] = []
        var start = 0
        while start < count {
            let end = min(count, start + int(in: 1...(chance(50) ? 8 : largest)))
            pieces.append(start..<end)
            start = end
        }
        return pieces
    }
}

// Names the seed that replays a failing case.
func seedNote(_ seed: UInt64) -> String {
    "seed 0x\(String(seed, radix: 16))"
}

// A note that `count` is outside `allowed`, or nothing.
func breach(_ count: Int, _ allowed: ClosedRange<Int>, _ what: String) -> [String] {
    allowed.contains(count) ? [] : ["\(count) \(what)"]
}
