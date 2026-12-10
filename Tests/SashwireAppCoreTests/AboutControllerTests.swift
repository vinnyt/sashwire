import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

// The About window: what each open shows, when it celebrates an update,
// and that it stays one window.
@MainActor
@Suite("About controller", .timeLimit(.minutes(1)))
struct AboutControllerTests {
    // One `AboutController` with a fake on every seam: this copy is
    // `version`, defaults remember `lastSeen`, the bundle holds
    // `resources`, and `loginItem` and `setup` say whether an earlier
    // launch offered the login item or saved setup's record. `maker`
    // builds the window when the controller asks.
    @MainActor
    struct Rig {
        static let bothLicenses = [
            "Sashwire-LICENSE.txt": "GNU GENERAL PUBLIC LICENSE",
            "Sparkle-LICENSE.txt": "Copyright (c) Sparkle",
        ]

        let maker = FakeAboutWindowMaker()
        let memory: FakeAboutMemory
        let links = FakeLinkOpener()
        let loginItem: FakeLoginItemMemory
        let controller: AboutController

        init(
            version: String? = "0.2.0", lastSeen: String? = "0.2.0",
            resources: [String: String] = bothLicenses,
            loginItem: FakeLoginItemMemory = FakeLoginItemMemory(),
            setup: FakeSetupMemory = FakeSetupMemory()
        ) {
            memory = FakeAboutMemory(lastSeen: lastSeen)
            self.loginItem = loginItem
            let bundle = FakeBundle(version: version, resources: resources)
            controller = AboutController(
                dependencies: AboutDependencies(
                    version: bundle, resources: bundle, memory: memory, loginItem: loginItem,
                    setup: setup, links: links, makeWindow: maker.make))
        }

        // The window, whether or not the controller built it yet.
        var window: FakeAboutWindow {
            maker.window
        }

        // Login item memory as an earlier launch of Sashwire left it.
        static func offered() -> FakeLoginItemMemory {
            let memory = FakeLoginItemMemory()
            memory.markOffered()
            return memory
        }

        // How many shown pages played the confetti.
        var bursts: Int {
            window.presented.filter(\.celebrates).count
        }
    }

    // MARK: - What it shows

    @Test("About shows the bundle's version and both licenses")
    func showsVersionAndLicenses() throws {
        let rig = Rig()

        rig.controller.open()

        let page = try #require(rig.window.presented.first)
        #expect(page.version == "Version 0.2.0")
        #expect(page.notice == nil)
        #expect(
            page.licenses == [
                LicenseText(license: .sashwire, text: "GNU GENERAL PUBLIC LICENSE"),
                LicenseText(license: .sparkle, text: "Copyright (c) Sparkle"),
            ])
    }

    @Test("outside a bundle, About shows Sashwire's own release")
    func versionOutsideABundle() throws {
        let rig = Rig(version: nil, lastSeen: nil)

        rig.controller.open()

        let page = try #require(rig.window.presented.first)
        #expect(page.version == "Version " + SashwireVersion.release)
        #expect(rig.memory.remembered == [SashwireVersion.release])
    }

    @Test("a missing license file shows a short not-available line")
    func missingLicense() throws {
        let rig = Rig(resources: ["Sashwire-LICENSE.txt": "GNU GENERAL PUBLIC LICENSE"])

        rig.controller.open()

        let page = try #require(rig.window.presented.first)
        #expect(
            page.licenses == [
                LicenseText(license: .sashwire, text: "GNU GENERAL PUBLIC LICENSE"),
                LicenseText(license: .sparkle, text: AboutContent.licenseMissing),
            ])
    }

    // MARK: - The updated notice and confetti

    @Test("with no remembered version: no notice, no confetti, and the version is remembered")
    func firstOpenRemembers() throws {
        let rig = Rig(lastSeen: nil)

        rig.controller.open()

        let page = try #require(rig.window.presented.first)
        #expect(page.notice == nil)
        #expect(!page.celebrates)
        #expect(rig.memory.remembered == ["0.2.0"])
    }

    @Test("after an update: Updated to 0.2.0 and confetti once, then the version is remembered")
    func updateCelebratesOnce() throws {
        let rig = Rig(lastSeen: "0.1.0")

        rig.controller.open()

        let page = try #require(rig.window.presented.first)
        #expect(page.notice == "Updated to 0.2.0")
        #expect(page.celebrates)
        #expect(rig.memory.remembered == ["0.2.0"])
    }

    @Test("the next open after an update shows nothing new")
    func nextOpenAfterUpdate() throws {
        let rig = Rig(lastSeen: "0.1.0")
        rig.controller.open()
        rig.window.send(.closed)

        rig.controller.open()

        let page = try #require(rig.window.presented.last)
        #expect(rig.window.presented.count == 2)
        #expect(page.notice == nil)
        #expect(!page.celebrates)
        #expect(rig.bursts == 1)
        #expect(rig.memory.remembered == ["0.2.0"])
    }

    @Test("a downgrade shows no notice and no confetti, and remembers the version")
    func downgrade() throws {
        let rig = Rig(lastSeen: "0.3.0")

        rig.controller.open()

        let page = try #require(rig.window.presented.first)
        #expect(page.notice == nil)
        #expect(!page.celebrates)
        #expect(rig.memory.remembered == ["0.2.0"])
    }

    @Test("the same version as last time shows no notice and remembers nothing new")
    func sameVersion() throws {
        let rig = Rig(lastSeen: "0.2.0")

        rig.controller.open()

        let page = try #require(rig.window.presented.first)
        #expect(page.notice == nil)
        #expect(rig.memory.remembered == [])
    }

    // MARK: - One window

    @Test("opening About twice keeps one window and brings it forward")
    func openTwiceKeepsOneWindow() {
        let rig = Rig(lastSeen: "0.1.0")

        rig.controller.open()
        rig.controller.open()

        #expect(rig.window.presented.count == 1)
        #expect(rig.window.forwardCount == 1)
        #expect(rig.bursts == 1)
        #expect(rig.memory.remembered == ["0.2.0"])
    }

    @Test("once closed, About opens again")
    func reopensAfterClose() {
        let rig = Rig()
        rig.controller.open()
        rig.window.send(.closed)

        rig.controller.open()

        #expect(rig.window.presented.count == 2)
        #expect(rig.window.forwardCount == 0)
    }

    @Test("the window is built on the first open, and only then")
    func windowBuiltOnce() {
        let rig = Rig()
        #expect(rig.maker.made == 0)

        rig.controller.open()
        rig.controller.open()
        rig.window.send(.closed)
        rig.controller.open()

        #expect(rig.maker.made == 1)
    }

    // MARK: - Links

    @Test("each chosen link opens in the default browser, in order")
    func choseLinks() {
        let rig = Rig()
        rig.controller.open()

        rig.window.send(.choseLink(AboutContent.creditURL))
        rig.window.send(.choseLink(AboutContent.websiteURL))

        #expect(
            rig.links.opened == ["https://vincenttoms.com", "https://sashwire.homelab.digital"])
    }
}
