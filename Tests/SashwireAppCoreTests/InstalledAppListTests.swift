import Foundation
import SashwireCore
import Testing

@testable import SashwireAppCore

@Suite("Which installed apps Sashwire.app lists")
struct InstalledAppListTests {
    typealias Fixtures = AppCoreFixtures

    // Notes as it is listed.
    private static let notes = InstalledApp(
        bundleID: "com.apple.Notes", name: "Notes", folder: .system, fileName: "Notes.app")

    // Sashwire.app itself, in ~/Applications.
    private static let sashwire = ScannedBundle(
        folder: .home,
        fileName: "Sashwire.app",
        url: URL(fileURLWithPath: "/Users/v/Applications/Sashwire.app"),
        bundleID: Fixtures.ownBundleID,
        displayName: "Sashwire",
        bundleName: nil
    )

    // The apps listed from `bundles`.
    private func apps(_ bundles: [ScannedBundle]) -> [InstalledApp] {
        InstalledAppList.apps(from: bundles, excludingBundleID: Fixtures.ownBundleID)
    }

    // The bundle in `scan` that `target` names, if it may be launched.
    private func find(_ target: LaunchTarget, in scan: [ScannedBundle]) -> ScannedBundle? {
        InstalledAppList.bundle(for: target, in: scan, excludingBundleID: Fixtures.ownBundleID)
    }

    // A scanned bundle, Notes in /System/Applications unless changed.
    private func bundle(
        display: String? = "Notes",
        name: String? = nil,
        file: String = "Notes.app",
        folder: AppFolder = .system,
        id: String? = "com.apple.Notes"
    ) -> ScannedBundle {
        ScannedBundle(
            folder: folder,
            fileName: file,
            url: URL(fileURLWithPath: "/Applications").appendingPathComponent(file),
            bundleID: id,
            displayName: display,
            bundleName: name
        )
    }

    @Test("the name is the display name, else the bundle name, else the file name")
    func names() {
        #expect(InstalledAppList.name(of: bundle(display: "Notes", name: "N")) == "Notes")
        #expect(InstalledAppList.name(of: bundle(display: " \u{200B}", name: "N")) == "N")
        #expect(
            InstalledAppList.name(of: bundle(display: nil, name: "\u{1B}", file: "Foo.app"))
                == "Foo")
        #expect(
            InstalledAppList.name(of: bundle(display: nil, name: nil, file: "Foo.app")) == "Foo")
    }

    @Test("a bundle without an identifier, or Sashwire itself, is left out")
    func leftOut() {
        // An empty identifier is none: unbundled processes' windows have
        // an empty one, so it could match their windows.
        let listed = apps([bundle(id: nil), bundle(id: ""), Self.sashwire, Fixtures.notesBundle])

        #expect(listed == [Self.notes])
    }

    @Test("two copies of one app are both listed")
    func twoCopies() {
        let xcodeID = "com.apple.dt.Xcode"
        let xcode = bundle(display: "Xcode", file: "Xcode.app", folder: .applications, id: xcodeID)
        let beta = bundle(
            display: "Xcode", file: "Xcode-beta.app", folder: .applications, id: xcodeID)
        let homeCopy = bundle(display: "Xcode", file: "Xcode.app", folder: .home, id: xcodeID)

        #expect(
            apps([xcode, beta, homeCopy]) == [
                InstalledApp(
                    bundleID: xcodeID, name: "Xcode", folder: .applications,
                    fileName: "Xcode-beta.app"),
                InstalledApp(
                    bundleID: xcodeID, name: "Xcode", folder: .applications, fileName: "Xcode.app"),
                InstalledApp(
                    bundleID: xcodeID, name: "Xcode", folder: .home, fileName: "Xcode.app"),
            ])
    }

    @Test("apps are sorted by name ignoring case, then folder order, then file name")
    func order() {
        // `.system` comes before `.home` in folder order, though not by label.
        let scan = [
            bundle(display: "Zed", file: "Zed.app", folder: .applications, id: "dev.zed"),
            bundle(display: "alpha", file: "A.app", folder: .home, id: "a.home"),
            bundle(display: "Alpha", file: "B.app", folder: .system, id: "a.b"),
            bundle(display: "alpha", file: "C.app", folder: .applications, id: "a.c"),
            bundle(display: "ALPHA", file: "A.app", folder: .applications, id: "a.a"),
        ]

        #expect(apps(scan).map(\.bundleID) == ["a.a", "a.c", "a.b", "a.home", "dev.zed"])
    }

    @Test("at most maxInstalledApps are listed")
    func capped() {
        // Five-digit numbers, so name order is number order.
        let scan = (0..<(WireLimits.maxInstalledApps + 4)).reversed().map { index in
            bundle(display: "App \(10_000 + index)", id: "app.\(index)")
        }

        let listed = apps(scan)

        #expect(listed.count == WireLimits.maxInstalledApps)
        #expect(listed.last?.name == "App \(10_000 + WireLimits.maxInstalledApps - 1)")
    }

    @Test("an over-long identifier or file name leaves the bundle out")
    func overlong() {
        // Two bytes a character, so the limit is in bytes, not characters.
        let longest = String(repeating: "é", count: WireLimits.maxStringBytes / 2)
        let tooLong = longest + "a"

        let listed = apps([
            bundle(id: tooLong),
            bundle(file: tooLong),
            bundle(display: "Kept", file: longest, id: longest),
        ])

        #expect(listed.map(\.name) == ["Kept"])
    }

    @Test("a long name is clamped for the wire")
    func clampedName() throws {
        let long = String(repeating: "n", count: 5000)

        let listed = try #require(apps([bundle(display: long)]).first)

        #expect(listed.name == WireLimits.clampedForWire(long))
        #expect(listed.name.utf8.count == WireLimits.maxStringBytes)
    }

    @Test("the reply always fits a control message")
    func fitsReply() {
        // Each name is as long as the wire allows and starts with its
        // number, so name order is number order. It is padded with 4-byte
        // characters, which keeps the blank-name check quick.
        let names = (0..<WireLimits.maxInstalledApps).map { index in
            let number = "\(10_000 + index)"
            let padding = WireLimits.maxStringBytes - number.utf8.count
            return number + String(repeating: "n", count: padding % 4)
                + String(repeating: "𝐧", count: padding / 4)
        }
        #expect(names.allSatisfy { $0.utf8.count == WireLimits.maxStringBytes })
        let scan = names.enumerated().map { bundle(display: $1, id: "app.\($0)") }
        let sorted = names.enumerated().map { index, name in
            InstalledApp(
                bundleID: "app.\(index)", name: name, folder: .system, fileName: "Notes.app")
        }

        let listed = apps(scan)

        #expect(!listed.isEmpty)
        #expect(listed == Array(sorted.prefix(listed.count)))
        #expect(throws: Never.self) { try WireEncoder.encode(.appsReply(.largest, listed)) }
        #expect(throws: WireError.self) {
            try WireEncoder.encode(.appsReply(.largest, Array(sorted.prefix(listed.count + 1))))
        }
    }

    // Review Focus 4. Each name sorts by its number and is as long as the
    // wire allows, but the last, whose length brings the reply of all 252
    // to one byte over the limit: without the largest id's 23 bytes, or
    // with a shorter id, they would all fit.
    @Test("the reply leaves room for the largest request id")
    func fitsLargestID() {
        let names = (0..<252).map { index in
            let number = "\(10_000 + index)"
            let length = index == 251 ? 1_909 : WireLimits.maxStringBytes
            return number + String(repeating: "n", count: length - number.utf8.count)
        }
        let scan = names.enumerated().map { bundle(display: $1, id: "app.\($0)") }
        let sorted = names.enumerated().map { index, name in
            InstalledApp(
                bundleID: "app.\(index)", name: name, folder: .system, fileName: "Notes.app")
        }
        let oneOver = WireError.messageTooLarge(
            type: MessageType.appsReply.rawValue, length: WireLimits.maxControlBytes + 1)

        let listed = apps(scan)

        #expect(throws: oneOver) { try WireEncoder.encode(.appsReply(.largest, sorted)) }
        #expect(listed == Array(sorted.dropLast()))
    }

    @Test("a launch target finds only its exact bundle")
    func findsBundle() {
        let blank = bundle(file: "Blank.app", id: "")
        let scan = [Self.sashwire, blank, Fixtures.notesBundle]
        let notes = Self.notes.target

        #expect(find(notes, in: scan) == Fixtures.notesBundle)
        for wrong in [
            LaunchTarget(bundleID: "com.apple.Notes2", folder: .system, fileName: "Notes.app"),
            LaunchTarget(bundleID: notes.bundleID, folder: .applications, fileName: "Notes.app"),
            LaunchTarget(bundleID: notes.bundleID, folder: .system, fileName: "Notes 2.app"),
            LaunchTarget(bundleID: Fixtures.ownBundleID, folder: .home, fileName: "Sashwire.app"),
            LaunchTarget(bundleID: "", folder: .system, fileName: "Blank.app"),
        ] {
            #expect(find(wrong, in: scan) == nil)
        }
    }
}
