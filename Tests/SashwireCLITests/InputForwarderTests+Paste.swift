import SashwireCore
import Testing

@testable import SashwireCLI

private typealias Rig = ForwarderRig

extension InputForwarderTests {
    // Pasted text, and scrolls summed. Kitty mode.
    @Suite("Input forwarder: pastes and scrolls", .timeLimit(.minutes(1)))
    struct PasteAndScroll {
        @Test("pasted text is typed, never read as keys or the prefix")
        func pasteTypesText() {
            let actions = Rig.forwarded("\u{1B}[200~a\u{1D}q\tb\r\u{1B}[201~")

            #expect(
                actions == [
                    Rig.down(0x00, "a"), Rig.up(0x00), Rig.down(0x0C, "q"), Rig.up(0x0C),
                    Rig.down(0x30), Rig.up(0x30), Rig.down(0x0B, "b"), Rig.up(0x0B),
                    Rig.down(0x24), Rig.up(0x24),
                ])
        }

        // Pasted text never reaches the prefix, so the key after a paste
        // must not take the Command meant for the paste's first character.
        @Test("a paste disarms the prefix, so the key after it goes without Command")
        func pasteDisarmsPrefix() {
            let actions = Rig.forwarded("\u{1D}\u{1B}[200~x\u{1B}[201~\u{7F}", .legacy)

            #expect(
                actions == [Rig.down(0x07, "x"), Rig.up(0x07), Rig.down(0x33), Rig.up(0x33)])
        }

        @Test("a paste types at most its character budget; the next paste has a new one")
        func pasteCapped() {
            var rig = Rig()
            let pasted = String(repeating: "a", count: InputForwarder.maxPasteCharacters + 1)

            #expect(rig.type("\u{1B}[200~\(pasted)\u{1B}[201~").count == 8_192)
            #expect(rig.type("\u{1B}[200~b\u{1B}[201~") == [Rig.down(0x0B, "b"), Rig.up(0x0B)])
        }

        @Test(
            "a CR at the end of one read and an LF at the start of the next are one Return",
            arguments: [
                ("\nb", [Rig.down(0x24), Rig.up(0x24), Rig.down(0x0B, "b"), Rig.up(0x0B)]),
                ("b", [Rig.down(0x24), Rig.up(0x24), Rig.down(0x0B, "b"), Rig.up(0x0B)]),
                ("\n", [Rig.down(0x24), Rig.up(0x24)]),
            ] as [(String, [ForwardAction])]
        )
        func pasteLineBreakAcrossReads(rest: String, typed: [ForwardAction]) {
            var rig = Rig()

            #expect(rig.type("\u{1B}[200~a\r") == [Rig.down(0x00, "a"), Rig.up(0x00)])
            #expect(rig.type("\(rest)\u{1B}[201~") == typed)
        }

        @Test("adjacent scrolls at one position are summed, in order")
        func coalescesScrolls() throws {
            var rig = Rig(pointer: try Rig.geometry())
            // ghostty-1.4.0-macos-mouse.tsv "wheel down" three times at (400, 250),
            // then "wheel up" at (30, 20): the picture's first pixel.
            let actions = rig.type(
                String(repeating: "\u{1B}[<65;400;250M", count: 3) + "\u{1B}[<64;30;20M")

            #expect(
                ForwardAction.coalesced(actions) == [
                    Rig.scroll(at: Rig.centre, y: -3), Rig.scroll(at: Point(x: 0, y: 0), y: 1),
                ])
        }

        @Test("a summed scroll is clamped to Int16")
        func coalescedScrollClamped() throws {
            var rig = Rig(pointer: try Rig.geometry())
            let wheel = rig.type("\u{1B}[<65;400;250M")
            let burst = Array(repeating: wheel, count: 40_000).flatMap(\.self)

            #expect(ForwardAction.coalesced(burst) == [Rig.scroll(at: Rig.centre, y: -32_768)])
        }

        @Test("scrolls for another window, position or modifiers, or apart, aren't summed")
        func scrollsKeptApart() {
            let left = Rig.scroll(at: Rig.centre, x: 1)
            let other = MouseEvent(
                windowID: 7, x: 8, y: 5, button: .noButton, action: .scroll, scrollX: 1,
                scrollY: 0, modifiers: [])
            let actions: [ForwardAction] = [
                left, .send(.mouse(other)), Rig.scroll(at: Point(x: 0, y: 5), x: 1),
                Rig.scroll(at: Rig.centre, x: 1, [.shift]), Rig.down(0), left, left, .quit,
            ]

            #expect(
                ForwardAction.coalesced(actions) == [
                    left, .send(.mouse(other)), Rig.scroll(at: Point(x: 0, y: 5), x: 1),
                    Rig.scroll(at: Rig.centre, x: 1, [.shift]), Rig.down(0),
                    Rig.scroll(at: Rig.centre, x: 2), .quit,
                ])
        }
    }
}
