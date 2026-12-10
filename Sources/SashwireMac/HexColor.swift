import AppKit

// A colour written as 0xRRGGBB, in sRGB, as the logo and the setup mockup
// give them. The setup palette and the confetti both read theirs here.
struct HexColor: Sendable {
    private static let channelMax: CGFloat = 255
    private static let channelMask: UInt32 = 0xFF

    // Where each channel sits in the value.
    private static let redShift: UInt32 = 16
    private static let greenShift: UInt32 = 8
    private static let blueShift: UInt32 = 0

    let hex: UInt32

    func nsColor(alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }

    func cgColor(alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }

    private var red: CGFloat {
        channel(Self.redShift)
    }

    private var green: CGFloat {
        channel(Self.greenShift)
    }

    private var blue: CGFloat {
        channel(Self.blueShift)
    }

    // A channel from 0 to 1.
    private func channel(_ shift: UInt32) -> CGFloat {
        CGFloat((hex >> shift) & Self.channelMask) / Self.channelMax
    }
}
