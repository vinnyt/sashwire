import SashwireTestSupport
import Testing

@testable import SashwireAppCore

@Suite("About content")
struct AboutContentTests {
    @Test("the header: title, tagline and version line")
    func header() {
        #expect(AboutContent.windowTitle == "About Sashwire")
        #expect(AboutContent.title == "Sashwire")
        #expect(AboutContent.tagline == "Your Mac's windows, in your terminal.")
        #expect(AboutContent.versionLine("0.2.0") == "Version 0.2.0")
    }

    @Test("the credit links to vincenttoms.com")
    func credit() {
        #expect(AboutContent.credit == "By Vincent Toms & Claude Code")
        #expect(AboutContent.creditPrefix + AboutContent.creditNames == AboutContent.credit)
        #expect(AboutContent.creditURL == "https://vincenttoms.com")
    }

    @Test("the acknowledgements, in order, with their links")
    func acknowledgements() {
        let expected = [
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

        #expect(AboutContent.acknowledgementsTitle == "Acknowledgements")
        #expect(AboutContent.acknowledgements == expected)
    }

    @Test("the footer and its buttons")
    func footer() {
        #expect(AboutContent.footer == "Free software under the GNU GPL v3")
        #expect(AboutContent.licensesTitle == "Licenses")
        #expect(AboutContent.websiteTitle == "Website")
        #expect(AboutContent.websiteURL == "https://sashwire.homelab.digital")
        #expect(AboutContent.doneTitle == "Done")
    }

    @Test(
        "the updated notice shows only for a version newer than the remembered one",
        arguments: [
            ("0.2.0", String?.none, String?.none),
            ("0.2.0", "0.2.0", nil),
            ("0.2.0", "0.1.0", "Updated to 0.2.0"),
            ("0.2.1", "0.2.0", "Updated to 0.2.1"),
            ("1.0.0", "0.99.99", "Updated to 1.0.0"),
        ]
    )
    func updatedNotice(current: String, lastSeen: String?, notice: String?) {
        #expect(AboutContent.updatedNotice(current: current, lastSeen: lastSeen) == notice)
    }

    // "0.10.0" sorts before "0.9.0" as text.
    @Test(
        "versions compare by number, not as text",
        arguments: [("0.10.0", "0.9.0", "Updated to 0.10.0"), ("0.9.0", "0.10.0", nil)]
    )
    func numericOrder(current: String, lastSeen: String, notice: String?) {
        #expect(AboutContent.updatedNotice(current: current, lastSeen: lastSeen) == notice)
    }

    @Test(
        "a downgrade shows no notice",
        arguments: [("0.1.0", "0.2.0"), ("0.2.0", "0.2.1"), ("0.99.99", "1.0.0")]
    )
    func downgrade(current: String, lastSeen: String) {
        #expect(AboutContent.updatedNotice(current: current, lastSeen: lastSeen) == nil)
    }

    // Bundle versions are always X.Y.Z (scripts/build_app.py); anything
    // else, such as a hand-edited default, celebrates nothing.
    @Test(
        "a version that isn't X.Y.Z shows no notice",
        arguments: [
            ("0.2.0", ""), ("0.2.0", "garbage"), ("0.2.0", "0.1"), ("0.2.0", "0.1.0.1"),
            ("0.2.0", "0.1.x"), ("0.2.0", "-1.0.0"), ("0.2.0", "0.1.0-dev"), ("0.2", "0.1.0"),
            ("0.2.0-dev", "0.1.0"),
        ]
    )
    func unreadable(current: String, lastSeen: String) {
        #expect(AboutContent.updatedNotice(current: current, lastSeen: lastSeen) == nil)
    }

    @Test("the defaults key for the last version seen, and the version before About")
    func defaults() {
        #expect(AboutDefaults.lastSeenVersionKey == "aboutLastSeenVersion")
        #expect(AboutDefaults.versionBeforeAbout == "0.1.0")
    }
}

@Suite("About licenses")
struct AboutLicenseTests {
    @Test(
        "each license names its file in Contents/Resources and its title",
        arguments: [
            (License.sashwire, "Sashwire-LICENSE.txt", "Sashwire · GNU GPL v3"),
            (.sparkle, "Sparkle-LICENSE.txt", "Sparkle · MIT License"),
        ]
    )
    func files(license: License, fileName: String, title: String) {
        #expect(license.fileName == fileName)
        #expect(license.title == title)
    }

    @Test("Sashwire's license comes first, then Sparkle's")
    func order() {
        #expect(License.allCases == [.sashwire, .sparkle])
    }

    @Test("a license file in the bundle shows its text")
    func present() {
        let bundle = FakeBundle(resources: ["Sparkle-LICENSE.txt": "Copyright (c) Sparkle"])

        #expect(AboutContent.licenseText(.sparkle, reader: bundle) == "Copyright (c) Sparkle")
    }

    @Test(
        "a missing or blank license file shows a short not-available line",
        arguments: [[:], ["Sashwire-LICENSE.txt": ""], ["Sashwire-LICENSE.txt": " \n\t\n"]]
    )
    func missing(resources: [String: String]) {
        let text = AboutContent.licenseText(.sashwire, reader: FakeBundle(resources: resources))

        #expect(text == AboutContent.licenseMissing)
        #expect(text == "This license isn't available in this copy of Sashwire.")
    }
}
