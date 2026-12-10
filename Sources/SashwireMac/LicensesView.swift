import AppKit
import SashwireAppCore
import SwiftUI

// The About window's Licenses sheet, as wide as the window: a choice of
// license over its text, selectable, wrapped to the box and scrolling
// down, in a box like the setup window's command boxes, and Done. Return
// and Esc close it.
//
//     Licenses
//     [ Sashwire · GNU GPL v3 | Sparkle · MIT ]
//     ╭──────────────────────────────────────╮
//     │      GNU GENERAL PUBLIC LICENSE      │  long lines wrap
//     │ …                                  ↓ │
//     ╰──────────────────────────────────────╯
//                                      (Done)
struct LicensesView: View {
    // Points.
    private static let width = AboutView.width
    private static let height: CGFloat = 480
    private static let inset: CGFloat = 20
    private static let gap: CGFloat = 12
    private static let titleSize: CGFloat = 17
    private static let radius: CGFloat = 8
    private static let hairline: CGFloat = 0.5

    let licenses: [LicenseText]
    let onDone: @MainActor () -> Void

    @State private var shown = License.sashwire

    var body: some View {
        let box = RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
        VStack(alignment: .leading, spacing: Self.gap) {
            Text(AboutContent.licensesTitle)
                .font(.system(size: Self.titleSize, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Picker(AboutContent.licensesTitle, selection: $shown) {
                ForEach(licenses, id: \.license) { item in
                    Text(item.license.title).tag(item.license)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            LicenseTextView(text: text)
                .background(box.fill(Color(nsColor: SetupPalette.fieldFill)))
                .overlay(
                    box.strokeBorder(
                        Color(nsColor: SetupPalette.fieldEdge), lineWidth: Self.hairline)
                )
                .clipShape(box)
            HStack {
                Spacer()
                Button(AboutContent.doneTitle) {
                    onDone()
                }
                .buttonStyle(ProminentCapsuleStyle())
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(Self.inset)
        .frame(width: Self.width, height: Self.height)
        .onExitCommand {
            onDone()
        }
    }

    // The chosen license's text; the line for a missing file if, somehow,
    // the page has none for it.
    private var text: String {
        licenses.first { $0.license == shown }?.text ?? AboutContent.licenseMissing
    }
}

// A license's text in AppKit's text view: it scrolls, selects and copies
// long text well. Read-only, in the small monospaced type, from the top.
// Lines wrap at the box's width, so the text only scrolls down: the
// licenses break their own lines wider than the sheet.
private struct LicenseTextView: NSViewRepresentable {
    // Points.
    private static let textSize: CGFloat = 11
    private static let margin = NSSize(width: 10, height: 10)

    let text: String

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        guard let view = scroll.documentView as? NSTextView else {
            return scroll
        }

        view.isEditable = false
        view.isSelectable = true
        view.drawsBackground = false
        view.textContainerInset = Self.margin
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = true
        return scroll
    }

    // Shows `text` when it changed, from its first line.
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView, view.string != text else {
            return
        }

        view.string = text
        view.font = .monospacedSystemFont(ofSize: Self.textSize, weight: .regular)
        view.textColor = .labelColor
        view.scroll(.zero)
    }
}
