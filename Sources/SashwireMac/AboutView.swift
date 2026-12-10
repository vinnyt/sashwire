import AppKit
import SashwireAppCore
import SwiftUI

// The About window's content, in the setup window's palette, type and
// spacing. It only lays out `AboutContent` and the page; links and
// buttons call `onLink` with their address.
//
//     ● ○ ○             title bar, title hidden
//            ╭────╮
//            │icon│      a slow teal and green glow drifts behind
//            ╰────╯
//           Sashwire
//     Your Mac's windows, in your terminal.
//          ( Version 0.2.0 )
//        ( ✓ Updated to 0.2.0 )    after an update only
//     By Vincent Toms & Claude Code ↗
//
//     ACKNOWLEDGEMENTS
//     ╭ Sparkle                          ↗ ╮
//     │ The update framework (MIT)         │
//     │ ────────────────────────────────── │
//     │ …                                  │
//     ╰ ScreenCaptureKit, Accessibility …  ╯
//
//     Free software under the GNU GPL v3
//          [Licenses]  (Website)
struct AboutView: View {
    // Points. The window is `width` wide; the top inset clears the title
    // bar's buttons.
    static let width: CGFloat = 380
    private static let inset: CGFloat = 20
    private static let topInset: CGFloat = 32
    private static let sectionGap: CGFloat = 20

    let page: AboutPage
    let icon: NSImage
    let onLink: @MainActor (String) -> Void

    @State private var showsLicenses = false

    var body: some View {
        VStack(spacing: Self.sectionGap) {
            AboutHeader(page: page, icon: icon)
            CreditLink(onLink: onLink)
            AcknowledgementList(onLink: onLink)
            footer
        }
        .padding(.horizontal, Self.inset)
        .padding(.top, Self.topInset)
        .padding(.bottom, Self.inset)
        .frame(width: Self.width)
        .background(alignment: .top) {
            AboutDrift()
        }
        .sheet(isPresented: $showsLicenses) {
            LicensesView(licenses: page.licenses) {
                showsLicenses = false
            }
        }
    }

    // The license line over Licenses and Website.
    private var footer: some View {
        VStack(spacing: AboutType.lineGap) {
            Text(AboutContent.footer)
                .font(.system(size: AboutType.smallSize))
                .foregroundStyle(.secondary)
            HStack(spacing: AboutType.buttonSpacing) {
                Button(AboutContent.licensesTitle) {
                    showsLicenses = true
                }
                .controlSize(.large)
                Button(AboutContent.websiteTitle) {
                    onLink(AboutContent.websiteURL)
                }
                .buttonStyle(ProminentCapsuleStyle())
            }
        }
    }
}

// Sizes the About window shares between its parts, from the setup
// window's scale.
enum AboutType {
    // Points.
    static let titleSize: CGFloat = 24
    static let bodySize = NSFont.systemFontSize
    static let smallSize: CGFloat = 11
    static let lineGap: CGFloat = 10
    static let buttonSpacing: CGFloat = 12

    // The setup window's palette, for SwiftUI. Each follows the
    // appearance it draws in.
    static var accent: Color { Color(nsColor: SetupPalette.accent) }
    static var link: Color { Color(nsColor: SetupPalette.link) }
    static var green: Color { Color(nsColor: SetupPalette.green) }
}

// Sashwire's icon over the title, the tagline, the version and, after an
// update, the notice.
private struct AboutHeader: View {
    // Points.
    private static let iconSide: CGFloat = 96
    private static let iconShadow: CGFloat = 8
    private static let iconLift: CGFloat = 3
    private static let shadowOpacity = 0.18
    private static let titleGap: CGFloat = 6
    private static let taglineGap: CGFloat = 2
    private static let versionGap: CGFloat = 12
    private static let noticeGap: CGFloat = 8

    let page: AboutPage
    let icon: NSImage

    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .frame(width: Self.iconSide, height: Self.iconSide)
                .shadow(
                    color: .black.opacity(Self.shadowOpacity), radius: Self.iconShadow,
                    y: Self.iconLift
                )
                .accessibilityHidden(true)
            Text(AboutContent.title)
                .font(.system(size: AboutType.titleSize, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
                .padding(.top, Self.titleGap)
            Text(AboutContent.tagline)
                .font(.system(size: AboutType.bodySize))
                .foregroundStyle(.secondary)
                .padding(.top, Self.taglineGap)
            Chip(text: page.version, style: .version)
                .padding(.top, Self.versionGap)
            if let notice = page.notice {
                Chip(text: notice, style: .notice)
                    .padding(.top, Self.noticeGap)
            }
        }
    }
}

// A short line in a capsule: the version, quiet, or the update notice,
// in green with a check, as the setup window's grant notice.
private struct Chip: View {
    enum Style {
        case version
        case notice
    }

    // Points.
    private static let horizontal: CGFloat = 10
    private static let vertical: CGFloat = 4
    private static let symbolGap: CGFloat = 5
    private static let hairline: CGFloat = 0.5
    private static let checkSymbol = "checkmark.circle.fill"

    let text: String
    let style: Style

    var body: some View {
        HStack(spacing: Self.symbolGap) {
            if style == .notice {
                Image(systemName: Self.checkSymbol)
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, AboutType.green)
                    .accessibilityHidden(true)
            }
            Text(text)
                .monospacedDigit()
                .textSelection(.enabled)
        }
        .font(.system(size: AboutType.smallSize, weight: style == .notice ? .semibold : .medium))
        .foregroundStyle(style == .notice ? .primary : .secondary)
        .padding(.horizontal, Self.horizontal)
        .padding(.vertical, Self.vertical)
        .background(Capsule().fill(Color(nsColor: fill)))
        .overlay(Capsule().strokeBorder(Color(nsColor: edge), lineWidth: Self.hairline))
    }

    private var fill: NSColor {
        style == .notice ? SetupPalette.noticeFill : SetupPalette.cardFill
    }

    private var edge: NSColor {
        style == .notice ? SetupPalette.noticeEdge : SetupPalette.cardEdge
    }
}

// "By" and the names, in the link colour, opening the credit's address.
// VoiceOver reads it as one link.
private struct CreditLink: View {
    let onLink: @MainActor (String) -> Void

    var body: some View {
        Button {
            onLink(AboutContent.creditURL)
        } label: {
            HStack(spacing: 0) {
                Text(AboutContent.creditPrefix)
                    .foregroundStyle(.secondary)
                Text(AboutContent.creditNames)
                    .fontWeight(.medium)
                    .foregroundStyle(AboutType.link)
                OutLinkArrow()
            }
            .font(.system(size: AboutType.bodySize))
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AboutContent.credit)
        .accessibilityAddTraits(.isLink)
    }
}

// The small arrow after a link: it opens in the browser.
struct OutLinkArrow: View {
    // Points.
    private static let size: CGFloat = 9
    private static let gap: CGFloat = 4
    private static let symbol = "arrow.up.right"

    var body: some View {
        Image(systemName: Self.symbol)
            .font(.system(size: Self.size, weight: .bold))
            .foregroundStyle(AboutType.link)
            .padding(.leading, Self.gap)
            .accessibilityHidden(true)
    }
}
