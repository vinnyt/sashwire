import Foundation
import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias Loop = ShowFlowLoopTests

// What a one-pane run writes to the terminal, recorded against 1.1: the
// goldens are 1.1's bytes, but for compressed pixels. A change that
// alters what one pane writes fails here; never edit a golden to pass.
// A test here that times out waits for a write that never came: a write
// count changed, which is a byte change. Investigate it; never edit a
// golden to make a later task pass.
@Suite("One pane's terminal output", .timeLimit(.minutes(1)))
struct OnePaneOutputTests {
    // 12 rows by 40 columns of 10 × 20-pixel cells, so golden lines stay
    // short.
    static let size = TerminalWindowSize(rows: 12, columns: 40, pixelWidth: 400, pixelHeight: 240)

    // 14 rows by 48 columns: the size a refit grows the terminal to.
    static let refitSize = TerminalWindowSize(
        rows: 14, columns: 48, pixelWidth: 480, pixelHeight: 280)

    // Window 42's pane under the title row of `size`, and of `refitSize`.
    static let pane = PaneSize(windowID: 42, pixelWidth: 400, pixelHeight: 220)
    static let refitPane = PaneSize(windowID: 42, pixelWidth: 480, pixelHeight: 260)

    // A show of Safari in a terminal of `size`.
    private static func rig() -> ShowRig {
        ShowRig(terminal: FakeTerminal(.size(size)))
    }

    // `Loop.frame(1)` as the next capture, with the first byte of the
    // pixel at `x`, `y` changed, so one tile differs.
    private static func frame(changingPixelAt x: Int, _ y: Int) -> Frame {
        let first = Loop.frame(1)
        var pixels = first.pixels
        pixels[pixels.startIndex + y * Int(first.bytesPerRow) + x * Frame.bytesPerPixel] = 0x99
        return Frame(
            windowID: first.windowID, sequence: 2, width: first.width, height: first.height,
            bytesPerRow: first.bytesPerRow, dirtyRects: [], pixels: pixels)
    }

    // The panes in `.resize` messages among `messages`.
    private static func resizes(_ messages: [Message]) -> [PaneSize] {
        messages.compactMap { message in
            guard case .resize(let pane) = message else {
                return nil
            }

            return pane
        }
    }

    @Test("a frame, then one changed tile, write what 1.1 writes")
    func frames() async {
        let rig = Self.rig()
        async let outcome = rig.run()
        await rig.answerProbe()

        rig.link.push(.frame(Loop.frame(1)))
        await rig.terminal.waitForWrites(4)
        rig.link.push(.frame(Self.frame(changingPixelAt: 9, 5)))
        await rig.terminal.waitForWrites(5)
        rig.terminal.type(ShowRig.quitKeys(.legacy))

        #expect(await outcome == ShowRig.quit)
        let text = Self.readable(rig.terminal.written)
        #expect(text == Self.framesGolden, "\(text)")
    }

    @Test("a refit writes what 1.1 writes and tells the app the new size")
    func refit() async {
        let rig = Self.rig()
        async let outcome = rig.run()
        await rig.answerProbe()
        rig.link.push(.frame(Loop.frame(1)))
        await rig.terminal.waitForWrites(4)

        // The redraw, then the frame drawn again where it now fits.
        rig.terminal.resize(to: .size(Self.refitSize))
        await rig.terminal.waitForWrites(6)
        await rig.link.waitForSent { !Self.resizes($0).isEmpty }
        rig.terminal.type(ShowRig.quitKeys(.legacy))

        #expect(await outcome == ShowRig.quit)
        let text = Self.readable(rig.terminal.written)
        #expect(text == Self.refitGolden, "\(text)")
        #expect(Self.resizes(rig.link.sent) == [Self.refitPane])
    }

    @Test("back to the picker and to the window again write what 1.1 writes")
    func backToPicker() async {
        let rig = Self.rig()
        async let outcome = rig.run()
        await rig.answerProbe()
        rig.link.push(.frame(Loop.frame(1)))
        await rig.terminal.waitForWrites(4)

        // Prefix w: the images deleted, then the picker's first page.
        rig.terminal.type("\u{1D}w")
        await rig.terminal.waitForWrites(6)
        await rig.link.waitForSent { $0.filter { $0 == .listRequest }.count == 2 }
        // The list: the picker's page again.
        rig.link.push(.listReply([AppFixtures.safari]))
        await rig.terminal.waitForWrites(7)
        // Enter on window 42: the screen cleared and its title row drawn.
        rig.terminal.type("\r")
        await rig.terminal.waitForWrites(8)
        await rig.link.waitForSent { $0.filter(ShowRig.isShow).count == 2 }
        // The first frame after it: drawn whole again.
        rig.link.push(.frame(Loop.frame(1)))
        await rig.terminal.waitForWrites(9)
        rig.terminal.type(ShowRig.quitKeys(.legacy))

        #expect(await outcome == ShowRig.quit)
        let text = Self.readable(rig.terminal.written)
        #expect(text == Self.pickerGolden, "\(text)")
        #expect(
            Array(rig.link.sent.dropFirst(ShowRig.openingSends).prefix(3)) == [
                .hide(windowID: 42), .listRequest, .show(Self.pane),
            ])
    }

    // `writes` as text to read and compare: ESC as ␛, each graphics
    // command's payload as …, a line per cursor move and per graphics
    // command, a `--` line between writes and ¶ at each line's end, so no
    // line ends in a space. A whole frame reads:
    //
    //     ␛[?2026h␛_Ga=d,d=A,q=2␛\¶
    //     ␛[2;3H␛_Ga=T,f=24,o=z,s=3,v=3,i=32,p=1,c=8,r=4,C=1,q=2,m=0;…␛\¶
    //     …
    //     ␛[?2026l¶
    static func readable(_ writes: [Data]) -> String {
        writes.map { write in
            lines(of: String(bytes: write, encoding: .utf8) ?? "(not UTF-8)")
                .map { $0.replacing("\u{1B}", with: "␛") + "¶" }
                .joined(separator: "\n")
        }
        .joined(separator: "\n--¶\n")
    }

    // `text` cut before each cursor move and after each graphics command,
    // each command's payload as `…`. Compressed pixels may differ between
    // macOS versions; the commands around them don't.
    private static func lines(of text: String) -> [String] {
        // A cursor move, or a graphics command: its control data, then its
        // payload, if any, then ST.
        let mark = /\x{1B}\[\d+;\d+H|(\x{1B}_G[^;\x{1B}]*)(;[^\x{1B}]*)?\x{1B}\\/
        var lines: [String] = []
        var line = ""
        var rest = Substring(text)
        while let match = rest.firstMatch(of: mark) {
            line += rest[..<match.range.lowerBound]
            if let command = match.output.1 {
                line += command + (match.output.2 == nil ? "" : ";…") + "\u{1B}\\"
                lines.append(line)
                line = ""
            } else {
                lines.append(line)
                line = String(match.output.0)
            }
            rest = rest[match.range.upperBound...]
        }
        lines.append(line + rest)
        return lines.filter { !$0.isEmpty }
    }
}

// 1.1's bytes, as `readable` shows them. Never edited to make a test pass.
extension OnePaneOutputTests {
    // Probe, session, title row, frame 1 whole, the tile with pixel
    // (9, 5), the cleanup.
    static let framesGolden = #"""
        ␛_Gi=31,s=1,v=1,a=q,t=d,f=24;…␛\¶
        ␛[?u␛[?1016$p␛[c¶
        --¶
        ␛[?1049h␛[?25l␛[?7l␛[?1000h␛[?1002h␛[?1006h␛[?1004h␛[?2004h¶
        --¶
        ␛[1;1H␛[2KSafari — GitHub¶
        --¶
        ␛[?2026h␛_Ga=d,d=A,q=2␛\¶
        ␛[2;3H␛_Ga=T,f=24,o=z,s=3,v=3,i=32,p=1,c=8,r=4,C=1,q=2,m=0;…␛\¶
        ␛[2;11H␛_Ga=T,f=24,o=z,s=4,v=3,i=33,p=1,c=8,r=4,C=1,q=2,m=0;…␛\¶
        ␛[2;19H␛_Ga=T,f=24,o=z,s=3,v=3,i=34,p=1,c=8,r=4,C=1,q=2,m=0;…␛\¶
        ␛[2;27H␛_Ga=T,f=24,o=z,s=4,v=3,i=35,p=1,c=8,r=4,C=1,q=2,m=0;…␛\¶
        ␛[2;35H␛_Ga=T,f=24,o=z,s=2,v=3,i=36,p=1,c=3,r=4,C=1,q=2,m=0;…␛\¶
        ␛[6;3H␛_Ga=T,f=24,o=z,s=3,v=4,i=37,p=1,c=8,r=4,C=1,q=2,m=0;…␛\¶
        ␛[6;11H␛_Ga=T,f=24,o=z,s=4,v=4,i=38,p=1,c=8,r=4,C=1,q=2,m=0;…␛\¶
        ␛[6;19H␛_Ga=T,f=24,o=z,s=3,v=4,i=39,p=1,c=8,r=4,C=1,q=2,m=0;…␛\¶
        ␛[6;27H␛_Ga=T,f=24,o=z,s=4,v=4,i=40,p=1,c=8,r=4,C=1,q=2,m=0;…␛\¶
        ␛[6;35H␛_Ga=T,f=24,o=z,s=2,v=4,i=41,p=1,c=3,r=4,C=1,q=2,m=0;…␛\¶
        ␛[10;3H␛_Ga=T,f=24,o=z,s=3,v=3,i=42,p=1,c=8,r=3,C=1,q=2,m=0;…␛\¶
        ␛[10;11H␛_Ga=T,f=24,o=z,s=4,v=3,i=43,p=1,c=8,r=3,C=1,q=2,m=0;…␛\¶
        ␛[10;19H␛_Ga=T,f=24,o=z,s=3,v=3,i=44,p=1,c=8,r=3,C=1,q=2,m=0;…␛\¶
        ␛[10;27H␛_Ga=T,f=24,o=z,s=4,v=3,i=45,p=1,c=8,r=3,C=1,q=2,m=0;…␛\¶
        ␛[10;35H␛_Ga=T,f=24,o=z,s=2,v=3,i=46,p=1,c=3,r=3,C=1,q=2,m=0;…␛\¶
        ␛[?2026l¶
        --¶
        ␛[?2026h¶
        ␛[6;19H␛_Ga=T,f=24,o=z,s=3,v=4,i=39,p=1,c=8,r=4,C=1,q=2,m=0;…␛\¶
        ␛[?2026l¶
        --¶
        ␛[?2004l␛[?1004l␛[?1006l␛[?1002l␛[?1000l␛_Ga=d,d=A,q=2␛\¶
        ␛[?25h␛[?7h␛[?1049l␛[c¶
        """#

    // Frame 1 in 12 × 40, the redraw at 14 × 48, frame 1 whole again
    // where it now fits.
    static let refitGolden = #"""
        ␛_Gi=31,s=1,v=1,a=q,t=d,f=24;…␛\¶
        ␛[?u␛[?1016$p␛[c¶
        --¶
        ␛[?1049h␛[?25l␛[?7l␛[?1000h␛[?1002h␛[?1006h␛[?1004h␛[?2004h¶
        --¶
        ␛[1;1H␛[2KSafari — GitHub¶
        --¶
        ␛[?2026h␛_Ga=d,d=A,q=2␛\¶
        ␛[2;3H␛_Ga=T,f=24,o=z,s=3,v=3,i=32,p=1,c=8,r=4,C=1,q=2,m=0;…␛\¶
        ␛[2;11H␛_Ga=T,f=24,o=z,s=4,v=3,i=33,p=1,c=8,r=4,C=1,q=2,m=0;…␛\¶
        ␛[2;19H␛_Ga=T,f=24,o=z,s=3,v=3,i=34,p=1,c=8,r=4,C=1,q=2,m=0;…␛\¶
        ␛[2;27H␛_Ga=T,f=24,o=z,s=4,v=3,i=35,p=1,c=8,r=4,C=1,q=2,m=0;…␛\¶
        ␛[2;35H␛_Ga=T,f=24,o=z,s=2,v=3,i=36,p=1,c=3,r=4,C=1,q=2,m=0;…␛\¶
        ␛[6;3H␛_Ga=T,f=24,o=z,s=3,v=4,i=37,p=1,c=8,r=4,C=1,q=2,m=0;…␛\¶
        ␛[6;11H␛_Ga=T,f=24,o=z,s=4,v=4,i=38,p=1,c=8,r=4,C=1,q=2,m=0;…␛\¶
        ␛[6;19H␛_Ga=T,f=24,o=z,s=3,v=4,i=39,p=1,c=8,r=4,C=1,q=2,m=0;…␛\¶
        ␛[6;27H␛_Ga=T,f=24,o=z,s=4,v=4,i=40,p=1,c=8,r=4,C=1,q=2,m=0;…␛\¶
        ␛[6;35H␛_Ga=T,f=24,o=z,s=2,v=4,i=41,p=1,c=3,r=4,C=1,q=2,m=0;…␛\¶
        ␛[10;3H␛_Ga=T,f=24,o=z,s=3,v=3,i=42,p=1,c=8,r=3,C=1,q=2,m=0;…␛\¶
        ␛[10;11H␛_Ga=T,f=24,o=z,s=4,v=3,i=43,p=1,c=8,r=3,C=1,q=2,m=0;…␛\¶
        ␛[10;19H␛_Ga=T,f=24,o=z,s=3,v=3,i=44,p=1,c=8,r=3,C=1,q=2,m=0;…␛\¶
        ␛[10;27H␛_Ga=T,f=24,o=z,s=4,v=3,i=45,p=1,c=8,r=3,C=1,q=2,m=0;…␛\¶
        ␛[10;35H␛_Ga=T,f=24,o=z,s=2,v=3,i=46,p=1,c=3,r=3,C=1,q=2,m=0;…␛\¶
        ␛[?2026l¶
        --¶
        ␛_Ga=d,d=A,q=2␛\¶
        ␛[2J¶
        ␛[1;1H␛[2KSafari — GitHub¶
        --¶
        ␛[?2026h␛_Ga=d,d=A,q=2␛\¶
        ␛[2;4H␛_Ga=T,f=24,o=z,s=3,v=3,i=32,p=1,c=8,r=4,C=1,q=2,m=0;…␛\¶
        ␛[2;12H␛_Ga=T,f=24,o=z,s=3,v=3,i=33,p=1,c=8,r=4,C=1,q=2,m=0;…␛\¶
        ␛[2;20H␛_Ga=T,f=24,o=z,s=3,v=3,i=34,p=1,c=8,r=4,C=1,q=2,m=0;…␛\¶
        ␛[2;28H␛_Ga=T,f=24,o=z,s=3,v=3,i=35,p=1,c=8,r=4,C=1,q=2,m=0;…␛\¶
        ␛[2;36H␛_Ga=T,f=24,o=z,s=3,v=3,i=36,p=1,c=8,r=4,C=1,q=2,m=0;…␛\¶
        ␛[2;44H␛_Ga=T,f=24,o=z,s=1,v=3,i=37,p=1,c=2,r=4,C=1,q=2,m=0;…␛\¶
        ␛[6;4H␛_Ga=T,f=24,o=z,s=3,v=3,i=38,p=1,c=8,r=4,C=1,q=2,m=0;…␛\¶
        ␛[6;12H␛_Ga=T,f=24,o=z,s=3,v=3,i=39,p=1,c=8,r=4,C=1,q=2,m=0;…␛\¶
        ␛[6;20H␛_Ga=T,f=24,o=z,s=3,v=3,i=40,p=1,c=8,r=4,C=1,q=2,m=0;…␛\¶
        ␛[6;28H␛_Ga=T,f=24,o=z,s=3,v=3,i=41,p=1,c=8,r=4,C=1,q=2,m=0;…␛\¶
        ␛[6;36H␛_Ga=T,f=24,o=z,s=3,v=3,i=42,p=1,c=8,r=4,C=1,q=2,m=0;…␛\¶
        ␛[6;44H␛_Ga=T,f=24,o=z,s=1,v=3,i=43,p=1,c=2,r=4,C=1,q=2,m=0;…␛\¶
        ␛[10;4H␛_Ga=T,f=24,o=z,s=3,v=3,i=44,p=1,c=8,r=4,C=1,q=2,m=0;…␛\¶
        ␛[10;12H␛_Ga=T,f=24,o=z,s=3,v=3,i=45,p=1,c=8,r=4,C=1,q=2,m=0;…␛\¶
        ␛[10;20H␛_Ga=T,f=24,o=z,s=3,v=3,i=46,p=1,c=8,r=4,C=1,q=2,m=0;…␛\¶
        ␛[10;28H␛_Ga=T,f=24,o=z,s=3,v=3,i=47,p=1,c=8,r=4,C=1,q=2,m=0;…␛\¶
        ␛[10;36H␛_Ga=T,f=24,o=z,s=3,v=3,i=48,p=1,c=8,r=4,C=1,q=2,m=0;…␛\¶
        ␛[10;44H␛_Ga=T,f=24,o=z,s=1,v=3,i=49,p=1,c=2,r=4,C=1,q=2,m=0;…␛\¶
        ␛[14;4H␛_Ga=T,f=24,o=z,s=3,v=1,i=50,p=1,c=8,r=1,C=1,q=2,m=0;…␛\¶
        ␛[14;12H␛_Ga=T,f=24,o=z,s=3,v=1,i=51,p=1,c=8,r=1,C=1,q=2,m=0;…␛\¶
        ␛[14;20H␛_Ga=T,f=24,o=z,s=3,v=1,i=52,p=1,c=8,r=1,C=1,q=2,m=0;…␛\¶
        ␛[14;28H␛_Ga=T,f=24,o=z,s=3,v=1,i=53,p=1,c=8,r=1,C=1,q=2,m=0;…␛\¶
        ␛[14;36H␛_Ga=T,f=24,o=z,s=3,v=1,i=54,p=1,c=8,r=1,C=1,q=2,m=0;…␛\¶
        ␛[14;44H␛_Ga=T,f=24,o=z,s=1,v=1,i=55,p=1,c=2,r=1,C=1,q=2,m=0;…␛\¶
        ␛[?2026l¶
        --¶
        ␛[?2004l␛[?1004l␛[?1006l␛[?1002l␛[?1000l␛_Ga=d,d=A,q=2␛\¶
        ␛[?25h␛[?7h␛[?1049l␛[c¶
        """#

    // Frame 1, prefix w's delete and the picker's page, the page once the
    // list came, then Enter: the screen cleared and the title row. Then
    // frame 1 again, whole: nothing of it is left on screen.
    static let pickerGolden = #"""
        ␛_Gi=31,s=1,v=1,a=q,t=d,f=24;…␛\¶
        ␛[?u␛[?1016$p␛[c¶
        --¶
        ␛[?1049h␛[?25l␛[?7l␛[?1000h␛[?1002h␛[?1006h␛[?1004h␛[?2004h¶
        --¶
        ␛[1;1H␛[2KSafari — GitHub¶
        --¶
        ␛[?2026h␛_Ga=d,d=A,q=2␛\¶
        ␛[2;3H␛_Ga=T,f=24,o=z,s=3,v=3,i=32,p=1,c=8,r=4,C=1,q=2,m=0;…␛\¶
        ␛[2;11H␛_Ga=T,f=24,o=z,s=4,v=3,i=33,p=1,c=8,r=4,C=1,q=2,m=0;…␛\¶
        ␛[2;19H␛_Ga=T,f=24,o=z,s=3,v=3,i=34,p=1,c=8,r=4,C=1,q=2,m=0;…␛\¶
        ␛[2;27H␛_Ga=T,f=24,o=z,s=4,v=3,i=35,p=1,c=8,r=4,C=1,q=2,m=0;…␛\¶
        ␛[2;35H␛_Ga=T,f=24,o=z,s=2,v=3,i=36,p=1,c=3,r=4,C=1,q=2,m=0;…␛\¶
        ␛[6;3H␛_Ga=T,f=24,o=z,s=3,v=4,i=37,p=1,c=8,r=4,C=1,q=2,m=0;…␛\¶
        ␛[6;11H␛_Ga=T,f=24,o=z,s=4,v=4,i=38,p=1,c=8,r=4,C=1,q=2,m=0;…␛\¶
        ␛[6;19H␛_Ga=T,f=24,o=z,s=3,v=4,i=39,p=1,c=8,r=4,C=1,q=2,m=0;…␛\¶
        ␛[6;27H␛_Ga=T,f=24,o=z,s=4,v=4,i=40,p=1,c=8,r=4,C=1,q=2,m=0;…␛\¶
        ␛[6;35H␛_Ga=T,f=24,o=z,s=2,v=4,i=41,p=1,c=3,r=4,C=1,q=2,m=0;…␛\¶
        ␛[10;3H␛_Ga=T,f=24,o=z,s=3,v=3,i=42,p=1,c=8,r=3,C=1,q=2,m=0;…␛\¶
        ␛[10;11H␛_Ga=T,f=24,o=z,s=4,v=3,i=43,p=1,c=8,r=3,C=1,q=2,m=0;…␛\¶
        ␛[10;19H␛_Ga=T,f=24,o=z,s=3,v=3,i=44,p=1,c=8,r=3,C=1,q=2,m=0;…␛\¶
        ␛[10;27H␛_Ga=T,f=24,o=z,s=4,v=3,i=45,p=1,c=8,r=3,C=1,q=2,m=0;…␛\¶
        ␛[10;35H␛_Ga=T,f=24,o=z,s=2,v=3,i=46,p=1,c=3,r=3,C=1,q=2,m=0;…␛\¶
        ␛[?2026l¶
        --¶
        ␛_Ga=d,d=A,q=2␛\¶
        --¶
        ␛[1;1H␛[2KSashwire — pick a window¶
        ␛[2;1H␛[2K> ▏¶
        ␛[3;1H␛[2K  ␛[2mReading windows…␛[0m¶
        ␛[4;1H␛[2K␛[7m▸ Launch…                               ␛[0m¶
        ␛[5;1H␛[2K¶
        ␛[6;1H␛[2K¶
        ␛[7;1H␛[2K¶
        ␛[8;1H␛[2K¶
        ␛[9;1H␛[2K¶
        ␛[10;1H␛[2K¶
        ␛[11;1H␛[2K¶
        ␛[12;1H␛[2K↑↓ move · Enter show · Esc back · Ctrl-…¶
        --¶
        ␛[1;1H␛[2KSashwire — pick a window¶
        ␛[2;1H␛[2K> ▏¶
        ␛[3;1H␛[2K␛[7m▸ Safari  GitHub                        ␛[0m¶
        ␛[4;1H␛[2K  Launch…¶
        ␛[5;1H␛[2K¶
        ␛[6;1H␛[2K¶
        ␛[7;1H␛[2K¶
        ␛[8;1H␛[2K¶
        ␛[9;1H␛[2K¶
        ␛[10;1H␛[2K¶
        ␛[11;1H␛[2K¶
        ␛[12;1H␛[2K↑↓ move · Enter show · Esc back · Ctrl-…¶
        --¶
        ␛[2J¶
        ␛[1;1H␛[2KSafari — GitHub¶
        --¶
        ␛[?2026h␛_Ga=d,d=A,q=2␛\¶
        ␛[2;3H␛_Ga=T,f=24,o=z,s=3,v=3,i=32,p=1,c=8,r=4,C=1,q=2,m=0;…␛\¶
        ␛[2;11H␛_Ga=T,f=24,o=z,s=4,v=3,i=33,p=1,c=8,r=4,C=1,q=2,m=0;…␛\¶
        ␛[2;19H␛_Ga=T,f=24,o=z,s=3,v=3,i=34,p=1,c=8,r=4,C=1,q=2,m=0;…␛\¶
        ␛[2;27H␛_Ga=T,f=24,o=z,s=4,v=3,i=35,p=1,c=8,r=4,C=1,q=2,m=0;…␛\¶
        ␛[2;35H␛_Ga=T,f=24,o=z,s=2,v=3,i=36,p=1,c=3,r=4,C=1,q=2,m=0;…␛\¶
        ␛[6;3H␛_Ga=T,f=24,o=z,s=3,v=4,i=37,p=1,c=8,r=4,C=1,q=2,m=0;…␛\¶
        ␛[6;11H␛_Ga=T,f=24,o=z,s=4,v=4,i=38,p=1,c=8,r=4,C=1,q=2,m=0;…␛\¶
        ␛[6;19H␛_Ga=T,f=24,o=z,s=3,v=4,i=39,p=1,c=8,r=4,C=1,q=2,m=0;…␛\¶
        ␛[6;27H␛_Ga=T,f=24,o=z,s=4,v=4,i=40,p=1,c=8,r=4,C=1,q=2,m=0;…␛\¶
        ␛[6;35H␛_Ga=T,f=24,o=z,s=2,v=4,i=41,p=1,c=3,r=4,C=1,q=2,m=0;…␛\¶
        ␛[10;3H␛_Ga=T,f=24,o=z,s=3,v=3,i=42,p=1,c=8,r=3,C=1,q=2,m=0;…␛\¶
        ␛[10;11H␛_Ga=T,f=24,o=z,s=4,v=3,i=43,p=1,c=8,r=3,C=1,q=2,m=0;…␛\¶
        ␛[10;19H␛_Ga=T,f=24,o=z,s=3,v=3,i=44,p=1,c=8,r=3,C=1,q=2,m=0;…␛\¶
        ␛[10;27H␛_Ga=T,f=24,o=z,s=4,v=3,i=45,p=1,c=8,r=3,C=1,q=2,m=0;…␛\¶
        ␛[10;35H␛_Ga=T,f=24,o=z,s=2,v=3,i=46,p=1,c=3,r=3,C=1,q=2,m=0;…␛\¶
        ␛[?2026l¶
        --¶
        ␛[?2004l␛[?1004l␛[?1006l␛[?1002l␛[?1000l␛_Ga=d,d=A,q=2␛\¶
        ␛[?25h␛[?7h␛[?1049l␛[c¶
        """#
}
