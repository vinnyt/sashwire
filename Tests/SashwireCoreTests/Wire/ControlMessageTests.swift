import Foundation
import Testing

@testable import SashwireCore

@Suite("Control messages", .timeLimit(.minutes(1)))
struct ControlMessageTests {
    @Test("every control message round-trips", arguments: roundTripSamples)
    func roundTrip(message: Message) throws {
        try expectRoundTrip(message)
    }

    @Test("messages at the count, level and length limits round-trip", arguments: atLimitSamples)
    func limitsAccepted(sample: LabelledMessage) throws {
        try expectRoundTrip(sample.message)
    }

    @Test("a body-less type is sent with an empty body")
    func bodylessLayout() throws {
        let expected = Data([0x00, 0x00, 0x00, 0x01, MessageType.listRequest.rawValue])
        #expect(try WireEncoder.encode(.listRequest) == [expected])
    }

    @Test("a body for a body-less type is malformed")
    func bodyForBodylessType() throws {
        // Valid JSON, but listRequest has no body at all.
        try expectMalformed(framed(type: .listRequest, body: Data("0".utf8)), .listRequest)
    }

    @Test("a body that isn't JSON is malformed", arguments: jsonTypes)
    func invalidJSON(type: MessageType) throws {
        try expectMalformed(framed(type: type, body: Data("{".utf8)), type)
    }

    @Test(
        "JSON of another payload is malformed",
        arguments: [
            (Message.status(sampleStatus), MessageType.menuReply),
            (.menuPress(MenuPress(windowID: windowID, index: 3)), .launch),
            (.error(ErrorReply(code: .malformed, message: "No")), .input),
        ]
    )
    func wrongShape(sent: Message, type: MessageType) throws {
        try expectMalformed(framed(type: type, body: try unvalidatedBody(sent)), type)
    }

    @Test(
        "invalid UTF-8 in a body is malformed",
        arguments: [
            Data([0xFF]),
            Data(#"{"bundleID":"a","folder":"home","fileName":""#.utf8) + Data([0xFF])
                + Data(#""}"#.utf8),
            Data(#"{"bundleID":"a","folder":"home","fileName":"\uD800"}"#.utf8),
        ]
    )
    func invalidUTF8Body(body: Data) throws {
        try expectMalformed(framed(type: .launch, body: body), .launch)
    }

    @Test("counts over their limits are malformed", arguments: overCountSamples)
    func countLimitsEnforced(sample: LabelledMessage) throws {
        try expectMalformed(try unvalidatedBytes(sample.message), sample.message.type)
    }

    @Test("menu levels must start at 0, rise by one and stay in range", arguments: badLevelSamples)
    func menuLevelsValidated(sample: LabelledMessage) throws {
        try expectMalformed(try unvalidatedBytes(sample.message), sample.message.type)
    }

    @Test("a string over the UTF-8 byte limit is malformed", arguments: longStringSamples)
    func longStringRejected(sample: LabelledMessage) throws {
        try expectMalformed(try unvalidatedBytes(sample.message), sample.message.type)
    }

    @Test("a non-finite mouse coordinate is refused", arguments: nonFiniteSamples)
    func nonFiniteMouseRejected(sample: LabelledMessage) {
        // JSON can't carry NaN or infinity, so the encoder is where they stop.
        #expect(throws: WireError.malformed(.input)) { try WireEncoder.encode(sample.message) }
    }

    @Test("a coordinate that overflows a Double is malformed")
    func hugeCoordinateMalformed() throws {
        let json = try unvalidatedBody(mouse(x: 0.5, y: 0))
        let body = try #require(String(bytes: json, encoding: .utf8))
        try #require(body.contains("0.5"))
        let hostile = body.replacing("0.5", with: "1e999")
        try expectMalformed(framed(type: .input, body: Data(hostile.utf8)), .input)
    }

    @Test(
        "the encoder refuses what the decoder would reject",
        arguments: overCountSamples + badLevelSamples + longStringSamples
    )
    func encoderValidatesToo(sample: LabelledMessage) {
        #expect(throws: WireError.malformed(sample.message.type)) {
            try WireEncoder.encode(sample.message)
        }
    }

    // Every string and count is within its limit, but together they make a
    // body the peer would refuse as too large.
    @Test("the encoder refuses a message over its type's size limit")
    func encoderEnforcesSizeLimit() throws {
        let count = WireLimits.maxControlBytes / WireLimits.maxStringBytes + 1
        let titled = (0..<count).map {
            WindowEntry(id: UInt32($0), title: atLimit, width: 800, height: 600)
        }
        let message = Message.listReply([app(windows: titled)])
        let length = try unvalidatedBody(message).count + 1
        #expect(length > WireLimits.maxControlBytes)
        #expect(throws: WireError.messageTooLarge(type: 0x03, length: length)) {
            try WireEncoder.encode(message)
        }
    }

    // The error follows the status in the same read, so the status body is
    // decoded from a slice in the middle of the decoder's buffer, sharing
    // its storage. With bytes held back, the error is split across two
    // reads and completes after the buffer is copied to fresh storage.
    @Test("several messages in one read decode in order", arguments: [0, 7])
    func manyInOneRead(heldBack: Int) throws {
        let status = Message.status(sampleStatus)
        let error = Message.error(ErrorReply(code: .noSuchWindow, message: "No window 42"))
        var stream = Data()
        for message in [Message.hello(.current), .listRequest, status, error] {
            stream.append(contentsOf: try WireEncoder.encode(message).joined())
        }

        let firstRead = stream.count - heldBack
        var decoder = WireDecoder()
        decoder.append(stream.prefix(firstRead))
        #expect(try decoder.next() == .hello(.current))
        #expect(try decoder.next() == .listRequest)
        #expect(try decoder.next() == status)

        if heldBack > 0 {
            #expect(try decoder.next() == nil)
            decoder.append(stream.dropFirst(firstRead))
        }

        #expect(try decoder.next() == error)
        #expect(try decoder.next() == nil)
    }
}

// A message with a short name, so test output names the case instead of
// printing a 10 000-entry menu.
struct LabelledMessage: Sendable, CustomTestStringConvertible {
    let testDescription: String
    let message: Message

    init(_ label: String, _ message: Message) {
        testDescription = label
        self.message = message
    }
}

// MARK: - Samples

private let windowID: UInt32 = 42

// Exactly at the limit (two UTF-8 bytes per character), and one byte over.
private let atLimit = String(repeating: "\u{E9}", count: WireLimits.maxStringBytes / 2)
private let overLimit = String(repeating: "a", count: WireLimits.maxStringBytes + 1)

// Fewer characters than the limit, but more bytes: the limit counts bytes.
private let overLimitInBytes = String(repeating: "\u{E9}", count: WireLimits.maxStringBytes / 2 + 1)

private let halfOfListLimit = WireLimits.maxListWindows / 2
private let firstLevelOverLimit = UInt8(WireLimits.maxMenuLevel) + 1

private let sampleStatus = Status(
    remoteViewing: .allowed,
    screenRecording: .granted,
    accessibility: .denied
)

// Every type whose body is JSON.
private let jsonTypes: [MessageType] = [
    .listReply, .launch, .show, .hide, .input, .resize,
    .menuRequest, .menuReply, .menuPress, .status, .error, .clientInfo,
    .appsReply, .launchReply, .raise,
]

private let roundTripSamples: [Message] = [
    .listRequest,
    .listReply([]),
    .listReply([
        app(
            name: "Safari",
            bundleID: "com.apple.Safari",
            windows: [
                WindowEntry(id: 7, title: "GitHub — 家族 👨‍👩‍👧", width: 1440, height: 900),
                WindowEntry(id: 8, title: "", width: 800, height: 600),
            ]
        ),
        app(),
    ]),
    .launch(LaunchTarget(bundleID: "com.apple.Notes", folder: .system, fileName: "Notes.app")),
    // Strings travel unchanged; they are sanitised only for display.
    .launch(LaunchTarget(bundleID: "a", folder: .home, fileName: "a\u{1B}[2Jb\"\\\u{0}")),
    .show(PaneSize(windowID: windowID, pixelWidth: 1600, pixelHeight: 1000)),
    .hide(windowID: windowID),
    key(text: "a", keyCode: 0, modifiers: [.shift, .command], phase: .down),
    key(text: "\u{E9}", keyCode: nil, modifiers: [], phase: .up),
    mouse(x: 10.5, y: 20.25, button: .left, action: .down, modifiers: [.control, .option]),
    mouse(x: 3, y: 4, button: .right, action: .drag),
    mouse(x: 0, y: 0, button: .middle, action: .up),
    mouse(x: 1, y: 2, button: .noButton, action: .move),
    mouse(x: 5, y: 6, button: .noButton, action: .scroll, scroll: (x: -3, y: 5)),
    .resize(PaneSize(windowID: windowID, pixelWidth: 800, pixelHeight: 600)),
    .menuRequest(windowID: windowID),
    .menuReply(
        MenuReply(
            windowID: windowID,
            entries: [
                MenuEntry(level: 0, title: "File", isEnabled: true),
                MenuEntry(level: 1, title: "New Note", isEnabled: true),
                MenuEntry(level: 1, title: "Open Recent", isEnabled: false),
                MenuEntry(level: 2, title: "Groceries", isEnabled: true),
                MenuEntry(level: 0, title: "Edit", isEnabled: true),
            ]
        )
    ),
    .menuReply(MenuReply(windowID: windowID, entries: [])),
    .menuPress(MenuPress(windowID: windowID, index: 3)),
    .status(sampleStatus),
    .status(Status(remoteViewing: .disallowed, screenRecording: .denied, accessibility: .granted)),
    .error(ErrorReply(code: .noSuchWindow, message: "No window 42")),
    .error(ErrorReply(code: .versionMismatch, message: "")),
]

private let atLimitSamples = [
    LabelledMessage(
        "title of maxStringBytes", .listReply([app(windows: [window(title: atLimit)])])),
    LabelledMessage(
        "maxListWindows across two apps",
        .listReply([
            app(windows: untitledWindows(halfOfListLimit)),
            app(windows: untitledWindows(WireLimits.maxListWindows - halfOfListLimit)),
        ])
    ),
    LabelledMessage("maxMenuEntries entries", menu(levels: flat(WireLimits.maxMenuEntries))),
    LabelledMessage("levels 0 to maxMenuLevel", menu(levels: Array(0..<firstLevelOverLimit))),
]

private let overCountSamples = [
    LabelledMessage(
        "maxMenuEntries + 1 entries", menu(levels: flat(WireLimits.maxMenuEntries + 1))),
    LabelledMessage("10 000 entries", menu(levels: flat(10_000))),
    LabelledMessage(
        "maxListWindows + 1 across two apps",
        .listReply([
            app(windows: untitledWindows(halfOfListLimit)),
            app(windows: untitledWindows(WireLimits.maxListWindows - halfOfListLimit + 1)),
        ])
    ),
    LabelledMessage(
        "5 000 windows",
        .listReply([app(windows: untitledWindows(2_500)), app(windows: untitledWindows(2_500))])
    ),
]

private let badLevelSamples = [
    LabelledMessage("first level 1", menu(levels: [1])),
    LabelledMessage("jump from 0 to 2", menu(levels: [0, 2])),
    LabelledMessage(
        "level 17 reached one step at a time", menu(levels: Array(0...firstLevelOverLimit))),
]

private let longStringSamples = [
    LabelledMessage("app name", .listReply([app(name: overLimit)])),
    LabelledMessage("bundle ID", .listReply([app(bundleID: overLimit)])),
    LabelledMessage("window title", .listReply([app(windows: [window(title: overLimit)])])),
    LabelledMessage(
        "window title over in bytes", .listReply([app(windows: [window(title: overLimitInBytes)])])),
    LabelledMessage(
        "launch bundle ID",
        .launch(LaunchTarget(bundleID: overLimit, folder: .applications, fileName: "Notes.app"))
    ),
    LabelledMessage("key text", key(text: overLimit)),
    LabelledMessage(
        "menu title",
        .menuReply(
            MenuReply(
                windowID: windowID,
                entries: [MenuEntry(level: 0, title: overLimit, isEnabled: true)])
        )
    ),
    LabelledMessage("error message", .error(ErrorReply(code: .internal, message: overLimit))),
]

private let nonFiniteSamples = [
    LabelledMessage("x NaN", mouse(x: .nan, y: 0)),
    LabelledMessage("y NaN", mouse(x: 0, y: .nan)),
    LabelledMessage("x infinity", mouse(x: .infinity, y: 0)),
    LabelledMessage("y minus infinity", mouse(x: 0, y: -.infinity)),
]

// MARK: - Builders

private func app(
    name: String = "Notes",
    bundleID: String = "com.apple.Notes",
    windows: [WindowEntry] = []
) -> AppEntry {
    AppEntry(pid: 501, bundleID: bundleID, name: name, windows: windows)
}

private func window(title: String) -> WindowEntry {
    WindowEntry(id: 1, title: title, width: 800, height: 600)
}

private func untitledWindows(_ count: Int) -> [WindowEntry] {
    (0..<count).map { WindowEntry(id: UInt32($0), title: "", width: 800, height: 600) }
}

private func flat(_ count: Int) -> [UInt8] {
    Array(repeating: 0, count: count)
}

private func menu(levels: [UInt8]) -> Message {
    let entries = levels.map { MenuEntry(level: $0, title: "Item", isEnabled: true) }
    return .menuReply(MenuReply(windowID: windowID, entries: entries))
}

private func key(
    text: String,
    keyCode: UInt16? = nil,
    modifiers: Modifiers = [],
    phase: KeyPhase = .down
) -> Message {
    let event = KeyEvent(
        windowID: windowID,
        keyCode: keyCode,
        text: text,
        modifiers: modifiers,
        phase: phase
    )
    return .input(.key(event))
}

private func mouse(
    x: Double,
    y: Double,
    button: MouseButton = .left,
    action: MouseAction = .move,
    scroll: (x: Int16, y: Int16) = (0, 0),
    modifiers: Modifiers = []
) -> Message {
    let event = MouseEvent(
        windowID: windowID,
        x: x,
        y: y,
        button: button,
        action: action,
        scrollX: scroll.x,
        scrollY: scroll.y,
        modifiers: modifiers
    )
    return .input(.mouse(event))
}
