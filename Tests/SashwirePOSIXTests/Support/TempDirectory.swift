import Foundation
import Testing

// The permission bits of a file mode, special bits included.
let permissionBits: mode_t = 0o7777

// A new, empty directory of one test's own under $TMPDIR, named
// cs-<8 hex digits> so socket paths inside it stay well under the 103-byte
// limit. The test removes it with `remove()`.
struct TempDirectory {
    let path: String

    init() throws {
        while true {
            let name = String(format: "cs-%08x", UInt32.random(in: .min ... .max))
            let candidate = (NSTemporaryDirectory() as NSString).appendingPathComponent(name)
            if mkdir(candidate, 0o700) == 0 {
                path = candidate
                return
            }

            // Another test's directory has that name: pick another.
            try #require(errno == EEXIST)
        }
    }

    // The path of `name` inside the directory.
    func appending(_ name: String) -> String {
        (path as NSString).appendingPathComponent(name)
    }

    // A new directory `name` inside, with exactly `mode`; its path.
    func makeDirectory(_ name: String, mode: mode_t) throws -> String {
        let directory = appending(name)
        try #require(mkdir(directory, 0o700) == 0)
        try #require(chmod(directory, mode) == 0)
        return directory
    }

    // A new empty regular file `name` inside; its path.
    func makeFile(_ name: String) throws -> String {
        let file = appending(name)
        try #require(FileManager.default.createFile(atPath: file, contents: Data()))
        return file
    }

    // A new symbolic link `name` inside, pointing at `target`; its path.
    func makeSymlink(_ name: String, to target: String) throws -> String {
        let link = appending(name)
        try #require(symlink(target, link) == 0)
        return link
    }

    // Removes the directory and everything in it.
    func remove() {
        do {
            try FileManager.default.removeItem(atPath: path)
        } catch {
            Issue.record(error, "couldn't remove \(path)")
        }
    }
}

// What `lstat` reports for `path`: the entry itself, never a symlink's
// target.
func fileStatus(_ path: String) throws -> stat {
    var info = stat()
    try #require(lstat(path, &info) == 0, "lstat \(path): errno \(errno)")
    return info
}

// Whether anything, even a dangling symlink, exists at `path`.
func entryExists(_ path: String) -> Bool {
    var info = stat()
    return lstat(path, &info) == 0
}
