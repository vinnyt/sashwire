#if DEBUG
    import AppKit
    import SashwireAppCore
    import SwiftUI

    // Xcode previews of the About window, each in light (left) and dark
    // (right) on the window's backdrop, and of its Licenses sheet. The
    // previews draw no title bar (the space at the top is where the
    // window's buttons sit) and play no confetti.

    #Preview("About") {
        AboutPreviews.window(notice: nil)
    }

    #Preview("About, just updated") {
        AboutPreviews.window(
            notice: AboutContent.updatedNotice(current: "0.2.0", lastSeen: "0.1.0"))
    }

    #Preview("Licenses") {
        LicensesView(licenses: AboutPreviews.licenses) {}
    }

    @MainActor
    private enum AboutPreviews {
        // Points between the light and the dark copy.
        private static let gap: CGFloat = 24

        // From the repository's root: Sashwire's logo and license, and
        // Sparkle's.
        private static let logoPath = "docs/assets/logo-1024.png"
        private static let licensePaths: [License: String] = [
            .sashwire: "LICENSE", .sparkle: "ThirdParty/Sparkle/LICENSE",
        ]

        // This file is Sources/SashwireMac/AboutPreviews.swift.
        private static let root = URL(filePath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()

        // The licenses as the bundle holds them, read from the repository.
        static var licenses: [LicenseText] {
            License.allCases.map { license in
                let path = licensePaths[license].map { root.appending(path: $0) }
                let text = path.flatMap { try? String(contentsOf: $0, encoding: .utf8) }
                return LicenseText(license: license, text: text ?? AboutContent.licenseMissing)
            }
        }

        // The window's content with `notice`, light then dark, side by
        // side.
        static func window(notice: String?) -> NSView {
            let page = AboutPage(
                version: AboutContent.versionLine("0.2.0"), notice: notice, licenses: licenses)
            let views = [NSAppearance.Name.aqua, .darkAqua].map { name in
                let view = onBackdrop(page)
                view.appearance = NSAppearance(named: name)
                return view
            }
            return SetupViews.stack(views, .horizontal, spacing: gap, alignment: .top)
        }

        // The page on the window's backdrop, which fits it. The preview's
        // own app isn't Sashwire, so the header borrows the logo.
        private static func onBackdrop(_ page: AboutPage) -> NSView {
            let icon = NSImage(contentsOf: root.appending(path: logoPath)) ?? NSImage()
            let content = NSHostingView(rootView: AboutView(page: page, icon: icon) { _ in })
            let backdrop = SetupViews.backdrop()
            content.translatesAutoresizingMaskIntoConstraints = false
            backdrop.addSubview(content)
            NSLayoutConstraint.activate([
                content.topAnchor.constraint(equalTo: backdrop.topAnchor),
                content.leadingAnchor.constraint(equalTo: backdrop.leadingAnchor),
                content.trailingAnchor.constraint(equalTo: backdrop.trailingAnchor),
                content.bottomAnchor.constraint(equalTo: backdrop.bottomAnchor),
            ])
            return backdrop
        }
    }
#endif
