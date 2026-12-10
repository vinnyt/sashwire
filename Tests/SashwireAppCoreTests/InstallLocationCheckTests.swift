import SashwireAppCore
import SashwireTestSupport
import Testing

private let applications = "/Applications/Sashwire.app"

// A copy opened where it was downloaded, which macOS runs from a
// temporary copy (App Translocation), and one opened on a disk image.
private let translocated =
    "/private/var/folders/x1/abc123/T/AppTranslocation/6A1D9C2E-0F3B-4C5D-8E7F-9A0B1C2D3E4F"
    + "/d/Sashwire.app"
private let diskImage = "/Volumes/Sashwire"
private let diskImageCopy = diskImage + "/Sashwire.app"

// A copy that has to move: its bundle, and the read-only volumes around
// it. The label names the case in test output.
struct MisplacedCopy: Sendable, CustomTestStringConvertible {
    let testDescription: String
    let bundle: String
    let readOnlyVolumes: [String]
}

private let misplaced = [
    MisplacedCopy(testDescription: "translocated", bundle: translocated, readOnlyVolumes: []),
    MisplacedCopy(
        testDescription: "on a disk image", bundle: diskImageCopy, readOnlyVolumes: [diskImage]),
]

// The person's home folder, their Applications folder in it, and a folder
// elsewhere that a link there could point to.
private let home = "/Users/v"
private let homeApplications = home + "/Applications"
private let elsewhere = "/Volumes/Apps"

// What is at ~/Applications, and the folder Open Applications Folder
// opens. The label names the case in test output.
struct HomeApplications: Sendable, CustomTestStringConvertible {
    let testDescription: String
    let paths: [String: ToolPathState]
    let gone: Set<String>
    let opened: String
}

// ~/Applications when following it reaches something, /Applications
// otherwise.
private let homeApplicationsCases = [
    HomeApplications(
        testDescription: "a folder", paths: [homeApplications: .otherFile], gone: [],
        opened: homeApplications),
    HomeApplications(
        testDescription: "a link to a folder",
        paths: [homeApplications: .link(pointingTo: elsewhere)], gone: [],
        opened: homeApplications),
    HomeApplications(testDescription: "missing", paths: [:], gone: [], opened: "/Applications"),
    HomeApplications(
        testDescription: "a link whose target is gone",
        paths: [homeApplications: .link(pointingTo: elsewhere)], gone: [elsewhere],
        opened: "/Applications"),
]

// Sashwire.app's first decision at launch: where this copy runs from,
// before setup, the login item, updates or sharing start. The fakes stand
// for the file system, the alert, Finder and quitting.
@MainActor
@Suite("Install location check")
struct InstallLocationCheckTests {
    // How a launch went: how often `start` ran, and what the prompt and
    // the log held when it first ran (nil if it never did).
    struct Launch {
        var starts = 0
        var promptAtStart: [FakeMovePrompt.Call]?
        var logAtStart: [SessionEvent]?
    }

    // A check of the copy at `bundle`, for a person whose home folder is
    // `home`, over a file system holding `paths`, whose alert is answered
    // `choice`.
    @MainActor
    struct Rig {
        let prompt: FakeMovePrompt
        let log = RecordingLog()
        let check: InstallLocationCheck

        init(
            bundle: String = applications, paths: [String: ToolPathState] = [:],
            readOnlyVolumes: [String] = [], gone: Set<String> = [], choice: MoveChoice = .quit
        ) {
            prompt = FakeMovePrompt(choice)
            check = InstallLocationCheck(
                bundle: bundle, homeDirectory: home,
                inspector: FakeToolPathInspector(
                    paths, readOnlyVolumes: readOnlyVolumes, gone: gone),
                prompt: prompt, log: log)
        }

        func launch() -> Launch {
            var launch = Launch()
            check.launch {
                if launch.starts == 0 {
                    launch.promptAtStart = prompt.calls
                    launch.logAtStart = log.events
                }
                launch.starts += 1
            }
            return launch
        }
    }

    @Test("a copy in Applications starts once, asking and logging nothing")
    func normalStarts() {
        let rig = Rig()

        let launch = rig.launch()

        #expect(launch.starts == 1)
        #expect(launch.promptAtStart == [])
        #expect(launch.logAtStart == [])
        #expect(rig.prompt.calls.isEmpty)
        #expect(rig.log.events.isEmpty)
    }

    @Test("a copy that has to move asks once, then quits without starting", arguments: misplaced)
    func misplacedQuits(copy: MisplacedCopy) {
        let rig = Rig(bundle: copy.bundle, readOnlyVolumes: copy.readOnlyVolumes, choice: .quit)

        let launch = rig.launch()

        #expect(launch.starts == 0)
        #expect(rig.prompt.calls == [.asked, .quit])
        #expect(rig.log.events.isEmpty)
    }

    // The path alone tells translocation, so a volume that can't be read
    // changes nothing.
    @Test(
        "a translocated copy whose volume can't be read still asks once and quits, logging nothing"
    )
    func translocatedUnknownQuits() {
        let rig = Rig(bundle: translocated, gone: [translocated], choice: .quit)

        let launch = rig.launch()

        #expect(launch.starts == 0)
        #expect(rig.prompt.calls == [.asked, .quit])
        #expect(rig.log.events.isEmpty)
    }

    // ~/Applications is where Sparkle can update without an
    // administrator's password, so it comes first when it is there.
    @Test(
        "Open Applications Folder opens ~/Applications, or /Applications without it, then quits",
        arguments: misplaced, homeApplicationsCases)
    func misplacedOpensApplications(copy: MisplacedCopy, folder: HomeApplications) {
        let rig = Rig(
            bundle: copy.bundle, paths: folder.paths, readOnlyVolumes: copy.readOnlyVolumes,
            gone: folder.gone, choice: .openApplicationsFolder)

        let launch = rig.launch()

        #expect(launch.starts == 0)
        #expect(rig.prompt.calls == [.asked, .opened(folder.opened), .quit])
    }

    // Sparkle and the tool link check again; the login item doesn't. A
    // compressed disk image, as apps ship on, always reports read-only,
    // so unknown can't hide one in practice.
    @Test("a copy whose volume can't be read logs one line without a path, then starts")
    func unknownLogsThenStarts() {
        let rig = Rig(gone: [applications])

        let launch = rig.launch()

        #expect(launch.starts == 1)
        #expect(launch.logAtStart == [.installLocationUnknown])
        #expect(rig.log.events.map(\.description) == ["install location unknown"])
        #expect(rig.prompt.calls.isEmpty)
    }

    @Test("the alert says what to do, in the fixed text")
    func textExact() {
        #expect(MoveText.title == "Move Sashwire to Applications")
        #expect(
            MoveText.body
                == "In Finder, drag Sashwire to your Applications folder, then open it from "
                + "there. Updates, the login item and the command-line tool only work from there.")
        #expect(MoveText.openFolderTitle == "Open Applications Folder")
        #expect(MoveText.quitTitle == "Quit")
    }
}
