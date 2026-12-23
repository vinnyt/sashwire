import Foundation

@testable import SashwireCore

// Random wire values and valid messages from a fixed seed, so every run
// makes the same ones. Integers and strings lean to their edges, where
// parsers break. A failing case prints its seed: `WireRandom(seed:)` with
// that seed replays it alone. The draws are `SeededRandom`'s, in Support.
struct WireRandom: SeededRandom {
    private var generator: SplitMix64

    init(seed: UInt64) {
        generator = SplitMix64(seed: seed)
    }

    mutating func next() -> UInt64 {
        generator.next()
    }
}

extension WireRandom {
    // Up to 24 UTF-8 bytes of awkward scalars or, one time in 50, nearly
    // `maxStringBytes`. Never over the limit.
    mutating func string() -> String {
        let budget = chance(2) ? WireLimits.maxStringBytes : int(in: 0...24)
        var scalars = String.UnicodeScalarView()
        var bytes = 0
        while true {
            let scalar = element(awkwardScalars)
            bytes += UTF8.width(scalar)
            guard bytes <= budget else {
                return String(scalars)
            }

            scalars.append(scalar)
        }
    }

    // A finite Double: a plain coordinate, or any finite bit pattern, such
    // as a subnormal, -0 or a huge value.
    mutating func coordinate() -> Double {
        guard chance(50) else {
            return Double(int(in: -40_000...40_000)) / 4
        }

        var value = Double.nan
        while !value.isFinite {
            value = Double(bitPattern: integer())
        }
        return value
    }
}

// Scalars that stress JSON escaping and UTF-8: quotes, backslashes,
// controls, separators, combining marks, noncharacters and emoji.
private let awkwardScalars =
    Array(
        "az AZ09.:%/-_'\"\\{}[],é家\u{301}\u{200B}\u{2028}\u{FEFF}\u{FFFF}\u{10FFFF}👨‍👩‍👧".unicodeScalars
    )
    + (UInt8(0x00)...0x1F).map(Unicode.Scalar.init) + ["\u{7F}"]

// MARK: - Messages

extension WireRandom {
    // A valid message of `type`, its fields random within WireLimits; nil
    // if `type` has no maker below.
    mutating func message(_ type: MessageType) -> Message? {
        guard let make = messageMakers[type] else {
            return nil
        }

        return make(&self)
    }

    mutating func appEntry(windows: ClosedRange<Int>) -> AppEntry {
        AppEntry(
            pid: integer(),
            bundleID: string(),
            name: string(),
            windows: array(windows) { $0.window() }
        )
    }

    mutating func window() -> WindowEntry {
        WindowEntry(id: integer(), title: string(), width: integer(), height: integer())
    }

    mutating func installedApp() -> InstalledApp {
        InstalledApp(
            bundleID: string(),
            name: string(),
            folder: element(AppFolder.allCases),
            fileName: string()
        )
    }

    mutating func launchTarget() -> LaunchTarget {
        LaunchTarget(bundleID: string(), folder: element(AppFolder.allCases), fileName: string())
    }

    mutating func paneSize() -> PaneSize {
        PaneSize(windowID: integer(), pixelWidth: integer(), pixelHeight: integer())
    }

    mutating func keyEvent() -> KeyEvent {
        KeyEvent(
            windowID: integer(),
            keyCode: chance(50) ? integer() : nil,
            text: string(),
            modifiers: Modifiers(rawValue: integer()),
            phase: element(cases(like: KeyPhase.down))
        )
    }

    mutating func mouseEvent() -> MouseEvent {
        MouseEvent(
            windowID: integer(),
            x: coordinate(),
            y: coordinate(),
            button: element(cases(like: MouseButton.left)),
            action: element(cases(like: MouseAction.move)),
            scrollX: integer(),
            scrollY: integer(),
            modifiers: Modifiers(rawValue: integer()),
            isPastEdge: chance(50)
        )
    }

    // Up to 20 entries in pre-order: each at most one level below the one
    // before, and never below `maxMenuLevel`.
    mutating func menuReply() -> MenuReply {
        var entries: [MenuEntry] = []
        var deepest = 0
        for _ in 0..<int(in: 0...20) {
            let level = chance(50) ? deepest : int(in: 0...deepest)
            entries.append(MenuEntry(level: UInt8(level), title: string(), isEnabled: chance(50)))
            deepest = min(level + 1, WireLimits.maxMenuLevel)
        }
        return MenuReply(windowID: integer(), entries: entries)
    }

    mutating func status() -> Status {
        Status(
            remoteViewing: element(cases(like: RemoteViewing.allowed)),
            screenRecording: element(cases(like: Permission.granted)),
            accessibility: element(cases(like: Permission.granted))
        )
    }

    mutating func errorReply() -> ErrorReply {
        ErrorReply(
            code: element(cases(like: ErrorCode.internal)), message: string(), key: errorKey())
    }

    // No key, a request's or a window's, a third of the time each.
    private mutating func errorKey() -> ErrorKey? {
        switch int(in: 0...2) {
        case 0: nil
        case 1: .request(requestID())
        default: .window(integer())
        }
    }

    // Any id, leaning to 0 and the largest, as `integer()` does.
    mutating func requestID() -> RequestID {
        RequestID(integer())
    }

    // Small, or one time in 25 at the dimension limit one way. Rows have
    // up to 7 bytes of padding; dirty rects lie inside, some of them empty.
    mutating func frame() -> Frame {
        let size = frameSize()
        let bytesPerRow = size.width * UInt32(Frame.bytesPerPixel) + UInt32(int(in: 0...7))
        return Frame(
            windowID: integer(),
            sequence: integer(),
            width: size.width,
            height: size.height,
            bytesPerRow: bytesPerRow,
            dirtyRects: array(0...4) { $0.rect(inside: size) },
            pixels: bytes(Int(size.height) * Int(bytesPerRow))
        )
    }

    private mutating func frameSize() -> (width: UInt32, height: UInt32) {
        let edge = UInt32(WireLimits.maxFrameDimension)
        switch int(in: 1...50) {
        case 1:
            return (edge, 1)
        case 2:
            return (1, edge)
        default:
            return (UInt32(int(in: 1...16)), UInt32(int(in: 1...16)))
        }
    }

    private mutating func rect(inside size: (width: UInt32, height: UInt32)) -> PixelRect {
        let left = UInt32(int(in: 0...Int(size.width)))
        let top = UInt32(int(in: 0...Int(size.height)))
        return PixelRect(
            x: left,
            y: top,
            width: UInt32(int(in: 0...Int(size.width - left))),
            height: UInt32(int(in: 0...Int(size.height - top)))
        )
    }
}

// MARK: - Enum cases

// Every case of each enum the fuzzer draws from. These enums aren't
// CaseIterable, which can only be synthesised in SashwireCore, and this
// change leaves SashwireCore alone. So each list comes from a switch with
// no `default`: a case added later stops this file compiling until it is
// handled here, beside the list it must join.

private func cases(like phase: KeyPhase) -> [KeyPhase] {
    switch phase {
    case .down, .up: [.down, .up]
    }
}

private func cases(like button: MouseButton) -> [MouseButton] {
    switch button {
    case .noButton, .left, .right, .middle: [.noButton, .left, .right, .middle]
    }
}

private func cases(like action: MouseAction) -> [MouseAction] {
    switch action {
    case .move, .down, .up, .drag, .scroll: [.move, .down, .up, .drag, .scroll]
    }
}

private func cases(like viewing: RemoteViewing) -> [RemoteViewing] {
    switch viewing {
    case .allowed, .disallowed: [.allowed, .disallowed]
    }
}

private func cases(like permission: Permission) -> [Permission] {
    switch permission {
    case .granted, .denied: [.granted, .denied]
    }
}

private func cases(like code: ErrorCode) -> [ErrorCode] {
    switch code {
    case .versionMismatch, .notAllowed, .permissionMissing, .viewOnly, .noSuchWindow,
        .noSuchApp, .malformed, .internal, .unsupported:
        [
            .versionMismatch, .notAllowed, .permissionMissing, .viewOnly, .noSuchWindow,
            .noSuchApp, .malformed, .internal, .unsupported,
        ]
    }
}

private typealias MessageMaker = @Sendable (inout WireRandom) -> Message

// One maker per message type. The round-trip suite fails for a type
// without one, so a new type can't go unfuzzed.
private let messageMakers: [MessageType: MessageMaker] = [
    .hello: { .hello(Hello(version: SashwireVersion.protocolVersion, release: $0.string())) },
    .listRequest: { .listRequest($0.requestID()) },
    .listReply: { random in
        .listReply(random.requestID(), random.array(0...3) { $0.appEntry(windows: 0...3) })
    },
    .launch: { .launch($0.requestID(), $0.launchTarget()) },
    .show: { .show($0.paneSize()) },
    .hide: { .hide(windowID: $0.integer()) },
    .frame: { .frame($0.frame()) },
    .input: { random in
        random.chance(50) ? .input(.key(random.keyEvent())) : .input(.mouse(random.mouseEvent()))
    },
    .resize: { .resize($0.paneSize()) },
    .menuRequest: { .menuRequest($0.requestID(), windowID: $0.integer()) },
    .menuReply: { .menuReply($0.requestID(), $0.menuReply()) },
    .menuPress: { .menuPress(MenuPress(windowID: $0.integer(), index: $0.integer())) },
    .status: { .status($0.status()) },
    .error: { .error($0.errorReply()) },
    .clientInfo: { random in
        .clientInfo(ClientInfo(sshClient: random.chance(50) ? random.string() : nil))
    },
    .appsRequest: { .appsRequest($0.requestID()) },
    .appsReply: { random in
        .appsReply(random.requestID(), random.array(0...4) { $0.installedApp() })
    },
    .launchReply: { .launchReply($0.requestID(), $0.appEntry(windows: 1...3)) },
    .raise: { .raise(windowID: $0.integer()) },
]
