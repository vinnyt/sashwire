import Testing

@testable import SashwireCore

@Suite("Clamping strings for the wire")
struct WireClampTests {
    @Test("text over the limit in ASCII keeps exactly the limit")
    func asciiOverLimit() {
        let text = String(repeating: "a", count: WireLimits.maxStringBytes + 10)
        let expected = String(repeating: "a", count: WireLimits.maxStringBytes)
        #expect(WireLimits.clampedForWire(text) == expected)
    }

    // Each starts one byte before the limit, so a byte or scalar cut would
    // keep part of it.
    @Test(
        "a character straddling the limit is dropped whole",
        arguments: ["👍", "👨‍👩‍👧", "🇯🇵", "e\u{301}"]
    )
    func straddlingCharacterDropped(character: String) {
        let kept = String(repeating: "a", count: WireLimits.maxStringBytes - 1)
        #expect(WireLimits.clampedForWire(kept + character + "b") == kept)
    }

    @Test("text exactly at the limit is unchanged")
    func atLimitUnchanged() {
        let text = String(repeating: "a", count: WireLimits.maxStringBytes - 4) + "👍"
        #expect(text.utf8.count == WireLimits.maxStringBytes)
        #expect(WireLimits.clampedForWire(text) == text)
    }

    @Test("short text is unchanged", arguments: ["", "Notes", "家族 👨‍👩‍👧"])
    func shortUnchanged(text: String) {
        #expect(WireLimits.clampedForWire(text) == text)
    }

    @Test("a first character longer than the limit leaves nothing")
    func hugeFirstCharacter() {
        // One character: a base letter and 3 000 two-byte combining accents.
        let text = "e" + String(repeating: "\u{301}", count: 3_000)
        #expect(WireLimits.clampedForWire(text).isEmpty)
    }

    @Test("a clamped title can always be sent")
    func clampedTitleEncodes() throws {
        let title = String(repeating: "\u{E9}", count: WireLimits.maxStringBytes)
        let window = WindowEntry(
            id: 1, title: WireLimits.clampedForWire(title), width: 1, height: 1)
        let app = AppEntry(pid: 1, bundleID: "com.example", name: "Example", windows: [window])
        _ = try WireEncoder.encode(.listReply(1, [app]))
    }
}
