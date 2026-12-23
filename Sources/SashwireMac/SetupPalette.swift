import AppKit

// The setup window's and drag helper's own colours, from the setup
// mockup's design A2: Sashwire's teal from docs/assets/logo.svg as the
// accent, a stronger tint on the current step's card, and a green for
// what is done. Each colour has a light and a dark value and follows the
// appearance it draws in; text uses the system's label colours.
//
// Each is built on use. AppKit may resolve a dynamic colour on any
// thread, so the providers capture only plain values and run anywhere.
enum SetupPalette {
    // An alpha in light mode, and one in dark mode.
    private struct Alphas {
        static let opaque = Alphas(light: 1, dark: 1)

        let light: CGFloat
        let dark: CGFloat
    }

    // Sashwire's teal, a little lighter in dark mode, and its link colour:
    // darker in light mode, lighter in dark mode, so links read on cards.
    private static let tealLight = HexColor(hex: 0x1F7A8C)
    private static let tealDark = HexColor(hex: 0x1A7F93)
    private static let linkLight = HexColor(hex: 0x155E6C)
    private static let linkDark = HexColor(hex: 0x5CC8D6)

    // Done: darker than the system green in light mode, for contrast.
    private static let greenLight = HexColor(hex: 0x1E9E45)
    private static let greenDark = HexColor(hex: 0x30D158)

    // Cautions: a cream that stays clean over the current card's teal in
    // light mode, and amber for tints and edges. Both too light for text.
    private static let cream = HexColor(hex: 0xFFF6DC)
    private static let amber = HexColor(hex: 0xF5B301)

    // Neutral overlays: black darkens in light mode, white lightens in
    // dark mode.
    private static let black = HexColor(hex: 0x000000)
    private static let white = HexColor(hex: 0xFFFFFF)

    /// The accent: the current step's number and its prominent button.
    static var accent: NSColor { tealAt(.opaque) }

    /// Link-style buttons: "Not now" and "Skip".
    static var link: NSColor { dynamic(linkLight, linkDark, .opaque) }

    /// Done steps' checks and the grant notice's check.
    static var green: NSColor { greenAt(.opaque) }

    /// The current step's card: a teal tint, and its edge.
    static var currentFill: NSColor { tealAt(Alphas(light: 0.14, dark: 0.24)) }
    static var currentEdge: NSColor { tealAt(Alphas(light: 0.34, dark: 0.44)) }

    /// Other steps' cards, and their edge.
    static var cardFill: NSColor { dynamic(black, white, Alphas(light: 0.04, dark: 0.05)) }
    static var cardEdge: NSColor { dynamic(black, white, Alphas(light: 0.05, dark: 0.06)) }

    /// The grant notice: a green tint, and its edge.
    static var noticeFill: NSColor { greenAt(Alphas(light: 0.13, dark: 0.13)) }
    static var noticeEdge: NSColor { greenAt(Alphas(light: 0.4, dark: 0.4)) }

    /// A caution: cream or an amber tint, and its edge.
    static var cautionFill: NSColor { dynamic(cream, amber, Alphas(light: 1, dark: 0.14)) }
    static var cautionEdge: NSColor { dynamic(amber, amber, Alphas(light: 0.6, dark: 0.45)) }

    /// A command's box on Ready: lighter than the card in light mode,
    /// darker in dark mode, like a text field; and its edge.
    static var fieldFill: NSColor { dynamic(white, black, Alphas(light: 0.78, dark: 0.22)) }
    static var fieldEdge: NSColor { dynamic(black, white, Alphas(light: 0.1, dark: 0.1)) }

    /// The drag helper's dashed ring around Sashwire's icon, and its fill.
    static var ring: NSColor { tealAt(Alphas(light: 0.7, dark: 0.7)) }
    static var ringFill: NSColor { tealAt(Alphas(light: 0.07, dark: 0.07)) }

    /// The ring around Sashwire's row in System Settings: lighter than the
    /// accent in dark mode, to stand out from the list.
    static var rowRing: NSColor { dynamic(tealLight, linkDark, .opaque) }

    private static func tealAt(_ alphas: Alphas) -> NSColor {
        dynamic(tealLight, tealDark, alphas)
    }

    private static func greenAt(_ alphas: Alphas) -> NSColor {
        dynamic(greenLight, greenDark, alphas)
    }

    // `light` in light mode, `dark` in dark mode (high-contrast ones
    // included), each at its alpha.
    private static func dynamic(_ light: HexColor, _ dark: HexColor, _ alphas: Alphas)
        -> NSColor
    {
        NSColor(name: nil) { @Sendable appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return isDark ? dark.nsColor(alpha: alphas.dark) : light.nsColor(alpha: alphas.light)
        }
    }
}
