import AppKit
import SashwireAppCore
import SwiftUI

// The About window's acknowledgements card, its drifting glow and its
// prominent button.

// The acknowledgements' heading over a card with one row each, as the
// setup window draws its cards. A row with a link opens it.
struct AcknowledgementList: View {
    // Points.
    private static let radius: CGFloat = 12
    private static let hairline: CGFloat = 0.5
    private static let headingGap: CGFloat = 6
    private static let headingInset: CGFloat = 4
    private static let tracking: CGFloat = 0.6

    let onLink: @MainActor (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Self.headingGap) {
            Text(AboutContent.acknowledgementsTitle)
                .textCase(.uppercase)
                .font(.system(size: AboutType.smallSize, weight: .semibold))
                .tracking(Self.tracking)
                .foregroundStyle(.secondary)
                .padding(.leading, Self.headingInset)
                .accessibilityAddTraits(.isHeader)
            rows
        }
    }

    private var rows: some View {
        let card = RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
        let items = AboutContent.acknowledgements
        return VStack(spacing: 0) {
            ForEach(items.indices, id: \.self) { index in
                if index > 0 {
                    Divider()
                        .overlay(Color(nsColor: SetupPalette.cardEdge))
                        .padding(.leading, AcknowledgementRow.insets.leading)
                }
                AcknowledgementRow(item: items[index], onLink: onLink)
            }
        }
        .background(card.fill(Color(nsColor: SetupPalette.cardFill)))
        .overlay(card.strokeBorder(Color(nsColor: SetupPalette.cardEdge), lineWidth: Self.hairline))
        .clipShape(card)
    }
}

// One acknowledgement: its name over its detail, and an arrow when it
// links somewhere. A linked row is a button, tinted while the pointer is
// over it; VoiceOver reads it as one link.
private struct AcknowledgementRow: View {
    // Points.
    static let insets = EdgeInsets(top: 9, leading: 12, bottom: 9, trailing: 12)
    private static let lineGap: CGFloat = 1
    private static let detailSize: CGFloat = 11

    let item: Acknowledgement
    let onLink: @MainActor (String) -> Void

    @State private var hovered = false

    var body: some View {
        if let url = item.url {
            Button {
                onLink(url)
            } label: {
                content
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
            .onHover { hovered = $0 }
            .accessibilityAddTraits(.isLink)
        } else {
            content
        }
    }

    // The name over the detail, then the arrow if the row links.
    private var content: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            VStack(alignment: .leading, spacing: Self.lineGap) {
                Text(item.name)
                    .font(.system(size: AboutType.bodySize, weight: .medium))
                Text(item.detail)
                    .font(.system(size: Self.detailSize))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if item.url != nil {
                OutLinkArrow()
            }
        }
        .padding(Self.insets)
        .contentShape(Rectangle())
        .background(hovered ? Color(nsColor: SetupPalette.currentFill) : .clear)
        .accessibilityElement(children: .combine)
    }
}

// Two soft glows, Sashwire's teal and green, drifting slowly behind the
// header: one cycle about every 20 seconds. Still under Reduce Motion.
// It takes no clicks and VoiceOver skips it.
struct AboutDrift: View {
    // Seconds: a whole cycle, and the time between frames, which is
    // plenty for a drift this slow.
    private static let cycle: Double = 20
    private static let frameInterval: Double = 1.0 / 30

    // Points: the area the glows fill, each glow's radius, and how far
    // each strays from its home.
    private static let height: CGFloat = 280
    private static let radius: CGFloat = 150
    private static let reachX: CGFloat = 56
    private static let reachY: CGFloat = 22

    // Each glow's home, from the centre of the top of the area.
    private static let tealHome = CGSize(width: -60, height: 90)
    private static let greenHome = CGSize(width: 70, height: 120)

    // How strong each glow is at its centre.
    private static let tealStrength = 0.26
    private static let greenStrength = 0.16

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let schedule = AnimationTimelineSchedule(
            minimumInterval: Self.frameInterval, paused: reduceMotion)
        TimelineView(schedule) { context in
            let angle = reduceMotion ? 0 : Self.angle(at: context.date)
            ZStack(alignment: .top) {
                glow(AboutType.accent, strength: Self.tealStrength)
                    .offset(Self.place(Self.tealHome, angle: angle))
                glow(AboutType.green, strength: Self.greenStrength)
                    .offset(Self.place(Self.greenHome, angle: angle + .pi))
            }
            .frame(maxWidth: .infinity, maxHeight: Self.height, alignment: .top)
        }
        .frame(height: Self.height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // Where in the cycle `date` falls, as an angle from 0 to 2π.
    private static func angle(at date: Date) -> Double {
        let seconds = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: cycle)
        return seconds / cycle * 2 * .pi
    }

    // `home`, moved along a wide loop by `angle`; the vertical part turns
    // twice as fast, so the path is a slow figure of eight. The glow's
    // own centre is `radius` below its top.
    private static func place(_ home: CGSize, angle: Double) -> CGSize {
        CGSize(
            width: home.width + reachX * cos(angle),
            height: home.height - radius + reachY * sin(2 * angle))
    }

    private func glow(_ color: Color, strength: Double) -> some View {
        Circle()
            .fill(
                RadialGradient(
                    colors: [color.opacity(strength), color.opacity(0)], center: .center,
                    startRadius: 0, endRadius: Self.radius)
            )
            .frame(width: 2 * Self.radius, height: 2 * Self.radius)
    }
}

// The setup window's prominent button, for SwiftUI: a capsule filled
// with Sashwire's teal, its title in white; darker while pressed, faded
// while disabled.
struct ProminentCapsuleStyle: ButtonStyle {
    // Points.
    private static let height: CGFloat = 28
    private static let padding: CGFloat = 14
    private static let fontSize: CGFloat = 13

    // How opaque the whole button draws while disabled.
    private static let disabledAlpha = 0.4

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let fill = SetupPalette.accent
        configuration.label
            .font(.system(size: Self.fontSize, weight: .medium))
            .foregroundStyle(.white)
            .padding(.horizontal, Self.padding)
            .frame(height: Self.height)
            .background(
                Capsule().fill(
                    Color(nsColor: configuration.isPressed ? fill.withSystemEffect(.pressed) : fill)
                )
            )
            .contentShape(Capsule())
            .opacity(isEnabled ? 1 : Self.disabledAlpha)
    }
}
