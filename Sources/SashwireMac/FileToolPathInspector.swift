import Foundation
import SashwireAppCore

/// Reads a path through `FileManager` with `lstat` semantics: a symbolic
/// link is reported as a link, and never followed.
@MainActor
public struct FileToolPathInspector: ToolPathInspecting {
    /// An inspector of the real file system.
    public init() {}

    /// The item's type, and a link's stored target. Nothing there, or a
    /// path that can't be read, reads as missing; the command that then
    /// makes the link checks the path again as it runs: `ln -s` without
    /// `-f` fails on a file or a link, and its `test ! -d` guard refuses
    /// a folder or a link to one that is there when the guard runs. A
    /// folder made after the guard still gets the link inside it. A link
    /// whose target can't be read reads as another file.
    public func state(at path: String) -> ToolPathState {
        let files = FileManager.default
        guard let attributes = try? files.attributesOfItem(atPath: path) else {
            return .missing
        }

        guard attributes[.type] as? FileAttributeType == .typeSymbolicLink else {
            return .otherFile
        }

        guard let target = try? files.destinationOfSymbolicLink(atPath: path) else {
            return .otherFile
        }

        return .link(pointingTo: target)
    }

    /// Whether `path` reaches something once its links are followed, as
    /// `FileManager` reads it: false for a link whose target is gone.
    public func resolves(at path: String) -> Bool {
        FileManager.default.fileExists(atPath: path)
    }

    /// The volume's read-only flag, as `URLResourceValues` reports it. A
    /// disk image is mounted read-only, and so is the copy macOS runs a
    /// translocated app from. A flag that can't be read, as when nothing
    /// is at `path`, is unknown.
    public func volumeAccess(at path: String) -> VolumeAccess {
        let values = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.volumeIsReadOnlyKey])
        guard let readOnly = values?.volumeIsReadOnly else {
            return .unknown
        }

        return readOnly ? .readOnly : .writable
    }
}
