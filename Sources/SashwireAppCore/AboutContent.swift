/// One credit under the About window's acknowledgements: what is
/// credited, what it is or who made it, and where to read more.
public struct Acknowledgement: Equatable, Sendable {
    /// What is credited, such as "Sparkle".
    public let name: String

    /// What it is, or who made it, such as "By Kovid Goyal".
    public let detail: String

    /// Where to read more, opened in the default browser; nil when it has
    /// no link.
    public let url: String?
}

/// A license Sashwire.app ships in `Contents/Resources`, which the About
/// window's Licenses shows. scripts/build_app.py copies each file there
/// under `fileName`.
public enum License: CaseIterable, Sendable {
    /// Sashwire's own license, the GNU GPL v3: the repository's LICENSE.
    case sashwire

    /// Sparkle's MIT license, which shipping Sparkle requires.
    case sparkle

    // The file's name in `Contents/Resources`.
    var fileName: String {
        switch self {
        case .sashwire:
            "Sashwire-LICENSE.txt"
        case .sparkle:
            "Sparkle-LICENSE.txt"
        }
    }

    /// What the license is, as Licenses labels it.
    public var title: String {
        switch self {
        case .sashwire:
            "Sashwire · GNU GPL v3"
        case .sparkle:
            "Sparkle · MIT License"
        }
    }
}

/// The About window's text, top to bottom, and its rules: when it
/// announces an update, and what a license reads when its file is
/// missing.
///
///     [icon]
///     Sashwire
///     Your Mac's windows, in your terminal.
///     Version 0.2.0
///     ✓ Updated to 0.2.0                    after an update only
///     By Vincent Toms & Claude Code ↗
///     ACKNOWLEDGEMENTS                      one row each, ↗ when linked
///     Free software under the GNU GPL v3
///     [Licenses]  [Website]
public enum AboutContent {
    /// The window's own title, hidden; VoiceOver and Mission Control read
    /// it.
    public static let windowTitle = "About Sashwire"

    /// The title at the top of the window: the app's name.
    public static let title = "Sashwire"

    /// The line under the title.
    public static let tagline = "Your Mac's windows, in your terminal."

    /// The credit, in two parts: "By " and the names, which link to
    /// `creditURL`.
    public static let creditPrefix = "By "

    /// The credit's names.
    public static let creditNames = "Vincent Toms & Claude Code"

    /// Where the credit links to.
    public static let creditURL = "https://vincenttoms.com"

    /// The acknowledgements' heading.
    public static let acknowledgementsTitle = "Acknowledgements"

    /// The acknowledgements, in the order they show.
    public static let acknowledgements = [
        Acknowledgement(
            name: "Sparkle", detail: "The update framework (MIT)",
            url: "https://sparkle-project.org"),
        Acknowledgement(
            name: "Kitty graphics and keyboard protocols", detail: "By Kovid Goyal",
            url: "https://sw.kovidgoyal.net/kitty/"),
        Acknowledgement(
            name: "Ghostty", detail: "The reference terminal, by Mitchell Hashimoto",
            url: "https://ghostty.org"),
        Acknowledgement(
            name: "ScreenCaptureKit, Accessibility and AppKit", detail: "By Apple", url: nil),
    ]

    /// The line above the footer's buttons.
    public static let footer = "Free software under the GNU GPL v3"

    /// The button that shows the licenses, and the licenses' heading.
    public static let licensesTitle = "Licenses"

    /// The button that opens `websiteURL`.
    public static let websiteTitle = "Website"

    /// Sashwire's website.
    public static let websiteURL = "https://sashwire.homelab.digital"

    /// The button that closes the licenses.
    public static let doneTitle = "Done"

    /// What a license reads when its file is missing from the bundle, or
    /// empty.
    public static let licenseMissing = "This license isn't available in this copy of Sashwire."

    private static let versionPrefix = "Version "
    private static let updatedPrefix = "Updated to "

    /// The whole credit, as VoiceOver reads it.
    public static var credit: String {
        creditPrefix + creditNames
    }

    /// The line under the tagline, such as "Version 0.2.0".
    public static func versionLine(_ version: String) -> String {
        versionPrefix + version
    }

    /// "Updated to `current`" when `current` is a newer X.Y.Z than the
    /// version seen before (`lastSeen`), compared by number; nil for the
    /// same version, a downgrade, either one not X.Y.Z, and the first time
    /// About opens, when there is nothing to compare with.
    public static func updatedNotice(current: String, lastSeen: String?) -> String? {
        guard let lastSeen, let seen = ReleaseNumber(lastSeen), let now = ReleaseNumber(current),
            seen < now
        else {
            return nil
        }

        return updatedPrefix + current
    }

    // `license`'s text, read through `reader` from `Contents/Resources`;
    // `licenseMissing` when the file is missing or holds only blanks, so
    // Licenses never shows an empty page.
    static func licenseText(_ license: License, reader: any ResourceReading) -> String {
        guard let text = reader.text(named: license.fileName),
            text.contains(where: { !$0.isWhitespace })
        else {
            return licenseMissing
        }

        return text
    }
}

// A release's X.Y.Z, compared part by part as numbers, so 0.10.0 comes
// after 0.9.0.
private struct ReleaseNumber: Comparable {
    private static let separator: Character = "."
    private static let partCount = 3

    private let parts: [Int]

    // Nil unless `text` is exactly three dot-separated runs of the digits
    // 0 to 9, each small enough for an `Int`: no sign, suffix or blank.
    init?(_ text: String) {
        let pieces = text.split(separator: Self.separator, omittingEmptySubsequences: false)
        let parts = pieces.compactMap { piece in
            piece.allSatisfy { $0.isASCII && $0.isNumber } ? Int(piece) : nil
        }
        guard pieces.count == Self.partCount, parts.count == Self.partCount else {
            return nil
        }

        self.parts = parts
    }

    static func < (lhs: ReleaseNumber, rhs: ReleaseNumber) -> Bool {
        lhs.parts.lexicographicallyPrecedes(rhs.parts)
    }
}
