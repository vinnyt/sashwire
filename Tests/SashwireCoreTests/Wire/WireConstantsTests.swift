import Testing

@testable import SashwireCore

// Type codes and limits are part of the wire protocol, and peers of other
// builds depend on them. Changing any of these values is a deliberate,
// breaking protocol change.
@Suite("Wire protocol constants")
struct WireConstantsTests {
    @Test(
        "message type codes are fixed",
        arguments: [
            (MessageType.hello, 0x01),
            (.listRequest, 0x02),
            (.listReply, 0x03),
            (.launch, 0x04),
            (.show, 0x05),
            (.hide, 0x06),
            (.frame, 0x07),
            (.input, 0x08),
            (.resize, 0x09),
            (.menuRequest, 0x0A),
            (.menuReply, 0x0B),
            (.menuPress, 0x0C),
            (.status, 0x0D),
            (.error, 0x0E),
            (.clientInfo, 0x0F),
            (.appsRequest, 0x10),
            (.appsReply, 0x11),
            (.launchReply, 0x12),
            (.raise, 0x13),
        ] as [(MessageType, UInt8)]
    )
    func typeCodes(type: MessageType, code: UInt8) {
        #expect(type.rawValue == code)
    }

    @Test(
        "error codes are fixed",
        arguments: [
            (ErrorCode.versionMismatch, "versionMismatch"),
            (.notAllowed, "notAllowed"),
            (.permissionMissing, "permissionMissing"),
            (.viewOnly, "viewOnly"),
            (.noSuchWindow, "noSuchWindow"),
            (.noSuchApp, "noSuchApp"),
            (.malformed, "malformed"),
            (.internal, "internal"),
            (.unsupported, "unsupported"),
        ] as [(ErrorCode, String)]
    )
    func errorCodesAreFixed(code: ErrorCode, raw: String) {
        #expect(code.rawValue == raw)
    }

    @Test("limits are fixed")
    func limits() {
        #expect(WireLimits.maxControlBytes == 1 << 20)
        #expect(WireLimits.maxFrameBytes == 64 << 20)
        #expect(WireLimits.maxFrameDimension == 8192)
        #expect(WireLimits.maxDirtyRects == 1024)
        #expect(WireLimits.maxStringBytes == 4096)
        #expect(WireLimits.maxListWindows == 4096)
        #expect(WireLimits.maxInstalledApps == 4096)
        #expect(WireLimits.maxMenuEntries == 4096)
        #expect(WireLimits.maxMenuLevel == 16)
        #expect(WireLimits.headerBytes == 5)
    }

    @Test("a frame's pixels are 4 bytes each: BGRA8")
    func bytesPerPixel() {
        #expect(Frame.bytesPerPixel == 4)
    }
}
