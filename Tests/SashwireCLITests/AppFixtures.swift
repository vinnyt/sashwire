import SashwireCore

// Apps and windows the CLI tests list, show and resolve.
enum AppFixtures {
    // Safari with one window: id 42, "GitHub".
    static let safari = safari(title: "GitHub")

    // Safari with one window, id 42, titled `title`.
    static func safari(title: String) -> AppEntry {
        AppEntry(
            pid: 100,
            bundleID: "com.apple.Safari",
            name: "Safari",
            windows: [WindowEntry(id: 42, title: title, width: 1440, height: 900)]
        )
    }

    // Notes with one window, id `windowID`, titled `title`.
    static func notes(
        _ windowID: UInt32, _ title: String, at place: WindowPlace? = nil
    ) -> AppEntry {
        AppEntry(
            pid: 200,
            bundleID: "com.apple.Notes",
            name: "Notes",
            windows: [
                WindowEntry(id: windowID, title: title, width: 800, height: 600, place: place)
            ]
        )
    }

    // An app called `name` with `windows`.
    static func app(_ name: String, windows: [WindowEntry]) -> AppEntry {
        AppEntry(pid: 300, bundleID: "com.example.app", name: name, windows: windows)
    }

    // A window with id `windowID` titled `title`.
    static func window(
        _ windowID: UInt32, _ title: String, at place: WindowPlace? = nil
    ) -> WindowEntry {
        WindowEntry(id: windowID, title: title, width: 640, height: 480, place: place)
    }

    // An installed app called `name` whose bundle is `fileName` in `folder`.
    static func installed(
        _ name: String,
        _ fileName: String,
        in folder: AppFolder = .applications
    ) -> InstalledApp {
        InstalledApp(bundleID: "com.example.app", name: name, folder: folder, fileName: fileName)
    }
}
