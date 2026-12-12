import Foundation
import Testing

@testable import SashwireCore

@Suite("Installed-app and launch messages", .timeLimit(.minutes(1)))
struct InstalledAppMessageTests {
    @Test("new messages survive encode and decode", arguments: roundTripSamples)
    func roundTrips(message: Message) throws {
        try expectRoundTrip(message)
    }

    @Test("messages at the count and length limits round-trip", arguments: atLimitSamples)
    func limitsAccepted(sample: LabelledMessage) throws {
        try expectRoundTrip(sample.message)
    }

    @Test(
        "new type bytes",
        arguments: [
            (Message.appsRequest(1), 0x10),
            (.appsReply(1, []), 0x11),
            (.launchReply(1, launched), 0x12),
        ] as [(Message, UInt8)]
    )
    func typeBytes(message: Message, code: UInt8) {
        #expect(message.type.rawValue == code)
    }

    @Test("more than maxInstalledApps apps is malformed both ways")
    func tooManyApps() throws {
        let message = Message.appsReply(1, apps(WireLimits.maxInstalledApps + 1))
        #expect(throws: WireError.malformed(.appsReply)) { try WireEncoder.encode(message) }
        try expectMalformed(try unvalidatedBytes(message), .appsReply)
    }

    // Pins the field names and labels a peer of another build relies on.
    @Test("hand-written bodies decode to their messages")
    func handWrittenBodies() throws {
        var decoder = try decoderAfterHello()
        decoder.append(framed(type: .launch, body: launchBody(folder: "system")))
        decoder.append(framed(type: .appsReply, body: appsBody(folder: "system")))
        #expect(try decoder.next() == .launch(1, notes.target))
        #expect(try decoder.next() == .appsReply(1, [notes]))
    }

    @Test("an unknown folder label is malformed")
    func unknownFolder() throws {
        try expectMalformed(framed(type: .launch, body: launchBody(folder: "downloads")), .launch)
        try expectMalformed(
            framed(type: .appsReply, body: appsBody(folder: "downloads")), .appsReply)
    }

    @Test("an over-long file name or identifier is malformed", arguments: overLimitSamples)
    func overlongStrings(sample: LabelledMessage) throws {
        let type = sample.message.type
        #expect(throws: WireError.malformed(type)) { try WireEncoder.encode(sample.message) }
        try expectMalformed(try unvalidatedBytes(sample.message), type)
    }

    @Test("launchReply with no windows is malformed")
    func launchReplyNeedsWindow() throws {
        let message = Message.launchReply(1, entry(windows: []))
        #expect(throws: WireError.malformed(.launchReply)) { try WireEncoder.encode(message) }
        try expectMalformed(try unvalidatedBytes(message), .launchReply)
    }

    @Test("launchReply with more than maxListWindows windows is malformed")
    func launchReplyWindowLimit() throws {
        let message = Message.launchReply(1, entry(windows: windows(WireLimits.maxListWindows + 1)))
        #expect(throws: WireError.malformed(.launchReply)) { try WireEncoder.encode(message) }
        try expectMalformed(try unvalidatedBytes(message), .launchReply)
    }

    @Test("folders cross as fixed labels and show as paths")
    func folderLabels() {
        #expect(
            AppFolder.allCases.map(\.rawValue)
                == ["applications", "utilities", "system", "systemUtilities", "home"])
        #expect(
            AppFolder.allCases.map(\.displayPath) == [
                "/Applications", "/Applications/Utilities", "/System/Applications",
                "/System/Applications/Utilities", "~/Applications",
            ])
    }

    @Test("an installed app's launch target names that copy of the app")
    func installedAppTarget() {
        let copy = InstalledApp(
            bundleID: "com.apple.dt.Xcode", name: "Xcode", folder: .applications,
            fileName: "Xcode-beta.app")
        let expected = LaunchTarget(
            bundleID: "com.apple.dt.Xcode", folder: .applications, fileName: "Xcode-beta.app")
        #expect(copy.target == expected)
    }
}

// MARK: - Samples

private let notes = InstalledApp(
    bundleID: "com.apple.Notes", name: "Notes", folder: .system, fileName: "Notes.app")

private let launched = entry(windows: [WindowEntry(id: 9, title: "", width: 600, height: 400)])

// Exactly at the limit (two UTF-8 bytes per character), and one byte over.
private let atLimit = String(repeating: "\u{E9}", count: WireLimits.maxStringBytes / 2)
private let overLimit = String(repeating: "a", count: WireLimits.maxStringBytes + 1)

private let roundTripSamples: [Message] = [
    .appsRequest(1),
    .appsReply(1, []),
    // Strings travel unchanged; they are sanitised only for display.
    .appsReply(
        1,
        [
            notes,
            InstalledApp(bundleID: "com.x", name: "a\u{1B}[2Jb", folder: .home, fileName: "X.app"),
        ]),
    .launch(1, LaunchTarget(bundleID: "com.apple.Notes", folder: .system, fileName: "Notes.app")),
    .launchReply(1, launched),
]

private let atLimitSamples = [
    LabelledMessage("maxInstalledApps apps", .appsReply(1, apps(WireLimits.maxInstalledApps))),
    LabelledMessage(
        "app strings of maxStringBytes",
        .appsReply(
            1,
            [
                InstalledApp(bundleID: atLimit, name: atLimit, folder: .home, fileName: atLimit)
            ])
    ),
    LabelledMessage(
        "launch strings of maxStringBytes",
        .launch(1, LaunchTarget(bundleID: atLimit, folder: .utilities, fileName: atLimit))
    ),
    LabelledMessage(
        "launchReply of maxListWindows windows",
        .launchReply(1, entry(windows: windows(WireLimits.maxListWindows)))
    ),
]

private let overLimitSamples = [
    LabelledMessage("app file name", .appsReply(1, [app(fileName: overLimit)])),
    LabelledMessage("app bundle ID", .appsReply(1, [app(bundleID: overLimit)])),
    LabelledMessage("app name", .appsReply(1, [app(name: overLimit)])),
    LabelledMessage("launch file name", .launch(1, target(fileName: overLimit))),
    LabelledMessage("launch bundle ID", .launch(1, target(bundleID: overLimit))),
    LabelledMessage("launched app name", .launchReply(1, entry(name: overLimit))),
    LabelledMessage(
        "launched window title",
        .launchReply(1, entry(windows: [WindowEntry(id: 1, title: overLimit, width: 1, height: 1)]))
    ),
]

// MARK: - Builders

private func app(
    bundleID: String = "com.apple.Notes",
    name: String = "Notes",
    fileName: String = "Notes.app"
) -> InstalledApp {
    InstalledApp(bundleID: bundleID, name: name, folder: .applications, fileName: fileName)
}

private func apps(_ count: Int) -> [InstalledApp] {
    (0..<count).map { app(fileName: "App \($0).app") }
}

private func target(
    bundleID: String = "com.apple.Notes",
    fileName: String = "Notes.app"
) -> LaunchTarget {
    LaunchTarget(bundleID: bundleID, folder: .applications, fileName: fileName)
}

private func entry(
    name: String = "Notes",
    windows: [WindowEntry] = [WindowEntry(id: 1, title: "", width: 800, height: 600)]
) -> AppEntry {
    AppEntry(pid: 7, bundleID: "com.apple.Notes", name: name, windows: windows)
}

private func windows(_ count: Int) -> [WindowEntry] {
    (0..<count).map { WindowEntry(id: UInt32($0), title: "", width: 800, height: 600) }
}

// A `launch` body as a peer writes it, naming `folder`, as request 1.
private func launchBody(folder: String) -> Data {
    let json =
        #"{"requestID":1,"bundleID":"com.apple.Notes","folder":"\#(folder)","#
        + #""fileName":"Notes.app"}"#
    return Data(json.utf8)
}

// An `appsReply` body as a peer writes it: one app, in `folder`,
// answering request 1.
private func appsBody(folder: String) -> Data {
    let appJSON =
        #"{"bundleID":"com.apple.Notes","name":"Notes","folder":"\#(folder)","#
        + #""fileName":"Notes.app"}"#
    return Data(#"{"requestID":1,"apps":[\#(appJSON)]}"#.utf8)
}
