// Where this copy of Sashwire.app runs from, as its launch reads it.
// Updates, the login item and the command-line tool only work from a
// copy that stays where it is.
enum InstallLocation: Equatable, Sendable {
    // The temporary, read-only copy macOS made of an app opened where it
    // was downloaded or unzipped (App Translocation).
    case translocated

    // A read-only volume, such as a mounted disk image.
    case readOnlyVolume

    // The volume's read-only flag couldn't be read.
    case unknown

    // Anywhere else, such as Applications.
    case normal

    // The folder macOS runs a translocated app from. An app opened where
    // it was downloaded or unzipped runs from a random read-only copy
    // that goes away, under a path such as
    //
    //     /private/var/folders/…/T/AppTranslocation/<UUID>/d/Sashwire.app
    private static let translocationFolder = "AppTranslocation"
    private static let pathSeparator: Character = "/"

    // Where the copy whose bundle is at `bundle` runs from, given what its
    // `volume` reads as. The path alone tells translocation, so only the
    // volume's flag can be unknown.
    static func of(bundle: String, volume: VolumeAccess) -> InstallLocation {
        if isTranslocated(bundle) {
            return .translocated
        }

        switch volume {
        case .readOnly:
            return .readOnlyVolume
        case .unknown:
            return .unknown
        case .writable:
            return .normal
        }
    }

    // Whether `path` lies inside macOS's translocation folder: a whole
    // component named exactly so, not a name that only contains it.
    static func isTranslocated(_ path: String) -> Bool {
        path.split(separator: pathSeparator).contains { $0 == translocationFolder }
    }
}
