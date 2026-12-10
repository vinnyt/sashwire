import Testing

@testable import SashwireAppCore

// A copy in Applications.
private let applications = "/Applications/Sashwire.app"

// A copy opened where it was downloaded: macOS runs it from a temporary,
// read-only copy that goes away (App Translocation).
private let translocated =
    "/private/var/folders/x1/abc123/T/AppTranslocation/6A1D9C2E-0F3B-4C5D-8E7F-9A0B1C2D3E4F"
    + "/d/Sashwire.app"

// A copy opened on a disk image.
private let diskImage = "/Volumes/Sashwire/Sashwire.app"

// Where launch decides this copy runs from, given its bundle's path and
// what its volume reads as.
@Suite("Install location")
struct InstallLocationTests {
    // The path alone tells: what its volume reads as doesn't matter.
    @Test(
        "a copy macOS translocated is translocated, whatever its volume reads as",
        arguments: [VolumeAccess.writable, .readOnly, .unknown])
    func translocatedCopy(volume: VolumeAccess) {
        #expect(InstallLocation.of(bundle: translocated, volume: volume) == .translocated)
    }

    @Test("a copy on a read-only volume, such as a disk image, is on a read-only volume")
    func readOnlyCopy() {
        #expect(InstallLocation.of(bundle: diskImage, volume: .readOnly) == .readOnlyVolume)
    }

    @Test("a copy whose volume can't be read is unknown")
    func unknownCopy() {
        #expect(InstallLocation.of(bundle: applications, volume: .unknown) == .unknown)
    }

    @Test("a copy on a writable volume, outside macOS's translocation folder, is normal")
    func normalCopy() {
        #expect(InstallLocation.of(bundle: applications, volume: .writable) == .normal)
    }

    // Only a folder named exactly AppTranslocation is macOS's.
    @Test(
        "a path that only contains the word AppTranslocation is normal",
        arguments: [
            "/Applications/AppTranslocationTools/Sashwire.app",
            "/Users/v/MyAppTranslocation/Sashwire.app",
        ])
    func translocationWordOnly(bundle: String) {
        #expect(InstallLocation.of(bundle: bundle, volume: .writable) == .normal)
    }
}
