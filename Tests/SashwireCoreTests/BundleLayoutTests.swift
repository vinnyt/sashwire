import SashwireCore
import Testing

@Suite("Bundle layout")
struct BundleLayoutTests {
    // The CLI finds its app from this path, and setup shows it in the
    // connect command; scripts/build_app.py puts the CLI there.
    @Test("the CLI sits in the bundle's Helpers folder")
    func helperPath() {
        #expect(BundleLayout.helperPath == "/Contents/Helpers/sashwire")
    }
}
