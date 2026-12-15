import Foundation
import Testing

@testable import SashwireCore

// Each WireLimits maximum, met exactly by a whole message and passed by
// one byte, entry or level. Some edges are pinned by their message types'
// suites too; this file lists every limit in one place. The declared
// length alone, at and past each type's limit, is in WireMutationTests.
@Suite("Wire limits at the edges", .timeLimit(.minutes(1)))
struct WireLimitEdgeTests {
    @Test("a JSON body padded to exactly the control limit decodes", arguments: jsonBodiedTypes)
    func paddedToLimit(type: MessageType) throws {
        let message = try sampleMessage(type)
        var decoder = try decoderAfterHello()
        decoder.append(try padded(message, toLength: WireLimits.maxControlBytes))
        #expect(try decoder.next() == message)
    }

    @Test(
        "a JSON body padded one byte past the control limit is refused", arguments: jsonBodiedTypes)
    func paddedPastLimit(type: MessageType) throws {
        let length = WireLimits.maxControlBytes + 1
        var decoder = try decoderAfterHello()
        decoder.append(try padded(try sampleMessage(type), toLength: length))
        #expect(throws: WireError.messageTooLarge(type: type.rawValue, length: length)) {
            try decoder.next()
        }
    }

    // About a million levels deep. JSONDecoder caps nesting, so the body
    // is refused cleanly instead of recursing until the stack runs out.
    @Test(
        "a JSON body of nested brackets filling the control limit is malformed",
        arguments: jsonBodiedTypes
    )
    func deepNesting(type: MessageType) throws {
        let brackets = Data(repeating: UInt8(ascii: "["), count: WireLimits.maxControlBytes - 1)
        try expectMalformed(framed(type: type, body: brackets), type)
    }

    @Test("a frame exactly at the frame limit decodes")
    func frameAtLimit() throws {
        let frame = paddedFrame(length: WireLimits.maxFrameBytes)
        var decoder = try decoderAfterHello()
        for segment in try WireEncoder.encode(.frame(frame)) {
            decoder.append(segment)
        }
        #expect(try decoder.next() == .frame(frame))
    }

    @Test("a value exactly at its limit decodes", arguments: limitEdges)
    func atLimitDecodes(edge: LimitEdge) throws {
        var decoder = try readyDecoder(for: edge.atLimit.type)
        for segment in try WireEncoder.encode(edge.atLimit) {
            decoder.append(segment)
        }
        #expect(try decoder.next() == edge.atLimit)
    }

    @Test("a value one past its limit is malformed", arguments: limitEdges)
    func pastLimitMalformed(edge: LimitEdge) throws {
        let type = edge.pastLimit.type
        var decoder = try readyDecoder(for: type)
        decoder.append(try uncheckedBytes(edge.pastLimit))
        #expect(throws: WireError.malformed(type)) { try decoder.next() }
    }

    // The fuzz suites rely on `limitBreaches` to catch a decoded value past
    // a limit: it must see every one, and pass the values at them.
    @Test("the fuzz limit check flags one past each limit, not the limit", arguments: limitEdges)
    func limitCheckSeesEdges(edge: LimitEdge) {
        #expect(limitBreaches(edge.atLimit).isEmpty)
        #expect(!limitBreaches(edge.pastLimit).isEmpty)
    }
}

// A message with a value exactly at a WireLimits maximum, and the same
// message with that value one past it.
struct LimitEdge: Sendable, CustomTestStringConvertible {
    let testDescription: String
    let atLimit: Message
    let pastLimit: Message

    init(_ label: String, _ atLimit: Message, _ pastLimit: Message) {
        testDescription = label
        self.atLimit = atLimit
        self.pastLimit = pastLimit
    }
}

// MARK: - Padding

// A fixed random message of `type`.
private func sampleMessage(_ type: MessageType) throws -> Message {
    var random = WireRandom(seed: 0xCA5_0044_0006 ^ UInt64(type.rawValue))
    let message = random.message(type)
    return try #require(message)
}

// `message` with spaces after its JSON body, which JSON ignores, so its
// length field reads `length`.
private func padded(_ message: Message, toLength length: Int) throws -> Data {
    let body = try unvalidatedBody(message)
    let spaces = Data(repeating: UInt8(ascii: " "), count: length - 1 - body.count)
    return framed(type: message.type, body: body + spaces)
}

// A 1×1 frame with one dirty rect, its one row padded so the whole
// message declares `length` bytes: type byte, metadata, rect and row.
private func paddedFrame(length: Int) -> Frame {
    let rowBytes = length - 1 - 26 - 16
    return Frame(
        windowID: 1,
        sequence: 1,
        width: 1,
        height: 1,
        bytesPerRow: UInt32(rowBytes),
        dirtyRects: [PixelRect(x: 0, y: 0, width: 1, height: 1)],
        pixels: Data(count: rowBytes)
    )
}

// MARK: - Edges

private let limitEdges = countEdges + stringEdges

private let maxDimension = UInt32(WireLimits.maxFrameDimension)

private let countEdges = [
    LimitEdge(
        "frame width",
        frame(width: maxDimension, height: 1),
        frame(width: maxDimension + 1, height: 1)
    ),
    LimitEdge(
        "frame height",
        frame(width: 1, height: maxDimension),
        frame(width: 1, height: maxDimension + 1)
    ),
    LimitEdge(
        "dirty rects", frame(rects: WireLimits.maxDirtyRects),
        frame(rects: WireLimits.maxDirtyRects + 1)),
    LimitEdge(
        "listed windows, across two apps",
        list(windows: WireLimits.maxListWindows),
        list(windows: WireLimits.maxListWindows + 1)
    ),
    LimitEdge(
        "windows of a launched app",
        .launchReply(1, app(windows: windows(WireLimits.maxListWindows))),
        .launchReply(1, app(windows: windows(WireLimits.maxListWindows + 1)))
    ),
    LimitEdge(
        "installed apps",
        .appsReply(1, installed(WireLimits.maxInstalledApps)),
        .appsReply(1, installed(WireLimits.maxInstalledApps + 1))
    ),
    LimitEdge(
        "menu entries",
        menu(levels: Array(repeating: 0, count: WireLimits.maxMenuEntries)),
        menu(levels: Array(repeating: 0, count: WireLimits.maxMenuEntries + 1))
    ),
    LimitEdge(
        "menu level",
        menu(levels: Array(0...UInt8(WireLimits.maxMenuLevel))),
        menu(levels: Array(0...UInt8(WireLimits.maxMenuLevel) + 1))
    ),
]

// "é" is two UTF-8 bytes: a string of exactly maxStringBytes bytes, and
// one a byte longer, though it has far fewer characters than the limit.
private let stringAtLimit = String(repeating: "\u{E9}", count: WireLimits.maxStringBytes / 2)
private let stringPastLimit = stringAtLimit + "a"

private let stringEdges = stringFields.map { label, make in
    LimitEdge(label, make(stringAtLimit), make(stringPastLimit))
}

// Every string field, each in a message that is valid apart from it.
private let stringFields: [(String, @Sendable (String) -> Message)] = [
    ("hello release", { .hello(Hello(version: SashwireVersion.protocolVersion, release: $0)) }),
    ("listed app bundle ID", { .listReply(1, [app(bundleID: $0)]) }),
    ("listed app name", { .listReply(1, [app(name: $0)]) }),
    ("listed window title", { .listReply(1, [app(windows: [window(title: $0)])]) }),
    ("launch bundle ID", { .launch(1, target(bundleID: $0)) }),
    ("launch file name", { .launch(1, target(fileName: $0)) }),
    ("launched app bundle ID", { .launchReply(1, app(bundleID: $0, windows: windows(1))) }),
    ("launched app name", { .launchReply(1, app(name: $0, windows: windows(1))) }),
    ("launched window title", { .launchReply(1, app(windows: [window(title: $0)])) }),
    ("installed app bundle ID", { .appsReply(1, [installedApp(bundleID: $0)]) }),
    ("installed app name", { .appsReply(1, [installedApp(name: $0)]) }),
    ("installed app file name", { .appsReply(1, [installedApp(fileName: $0)]) }),
    (
        "key text",
        { .input(.key(KeyEvent(windowID: 1, keyCode: nil, text: $0, modifiers: [], phase: .down))) }
    ),
    (
        "menu title",
        {
            .menuReply(
                1,
                MenuReply(windowID: 1, entries: [MenuEntry(level: 0, title: $0, isEnabled: true)]))
        }
    ),
    ("error message", { .error(ErrorReply(code: .internal, message: $0)) }),
    ("SSH client", { .clientInfo(ClientInfo(sshClient: $0)) }),
]

// MARK: - Builders

// A frame whose pixels fill it exactly, with `rects` whole-frame rects.
private func frame(width: UInt32 = 4, height: UInt32 = 2, rects: Int = 0) -> Message {
    let whole = PixelRect(x: 0, y: 0, width: width, height: height)
    let frame = Frame(
        windowID: 1,
        sequence: 1,
        width: width,
        height: height,
        bytesPerRow: width * UInt32(Frame.bytesPerPixel),
        dirtyRects: Array(repeating: whole, count: rects),
        pixels: Data(count: Int(height) * Int(width) * Frame.bytesPerPixel)
    )
    return .frame(frame)
}

// A list of two apps with `windows` windows between them.
private func list(windows count: Int) -> Message {
    let half = count / 2
    return .listReply(1, [app(windows: windows(half)), app(windows: windows(count - half))])
}

private func app(
    bundleID: String = "com.apple.Notes",
    name: String = "Notes",
    windows: [WindowEntry] = []
) -> AppEntry {
    AppEntry(pid: 501, bundleID: bundleID, name: name, windows: windows)
}

private func window(title: String) -> WindowEntry {
    WindowEntry(id: 1, title: title, width: 800, height: 600)
}

private func windows(_ count: Int) -> [WindowEntry] {
    (0..<count).map { WindowEntry(id: UInt32($0), title: "", width: 800, height: 600) }
}

private func target(bundleID: String = "com.apple.Notes", fileName: String = "Notes.app")
    -> LaunchTarget
{
    LaunchTarget(bundleID: bundleID, folder: .system, fileName: fileName)
}

private func installedApp(
    bundleID: String = "com.apple.Notes",
    name: String = "Notes",
    fileName: String = "Notes.app"
) -> InstalledApp {
    InstalledApp(bundleID: bundleID, name: name, folder: .system, fileName: fileName)
}

private func installed(_ count: Int) -> [InstalledApp] {
    Array(repeating: installedApp(), count: count)
}

private func menu(levels: [UInt8]) -> Message {
    let entries = levels.map { MenuEntry(level: $0, title: "Item", isEnabled: true) }
    return .menuReply(1, MenuReply(windowID: 1, entries: entries))
}
