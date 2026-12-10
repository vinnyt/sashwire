import SashwireAppCore
import Testing

@Suite("Capture error mapping")
struct CaptureErrorsTests {
    @Test("ScreenCaptureKit's user-declined code means Screen Recording is missing")
    func userDeclined() {
        #expect(CatalogError.userDeclinedCode == -3801)
        #expect(CatalogError(streamErrorCode: -3801) == .permissionMissing)
    }

    @Test("every other stream error code is a failure", arguments: [-3802, -3800, 0, 1])
    func otherCodes(code: Int) {
        #expect(CatalogError(streamErrorCode: code) == .failed)
    }

    @Test(
        "a catalog error becomes the capture error with the same meaning",
        arguments: [
            (CatalogError.permissionMissing, CaptureError.permissionMissing),
            (.failed, .failed),
        ])
    func catalogToCapture(catalog: CatalogError, capture: CaptureError) {
        #expect(CaptureError(catalog) == capture)
    }

    @Test("capture produces at most 20 frames a second")
    func frameRate() {
        #expect(CaptureConfig.maxFramesPerSecond == 20)
    }
}
