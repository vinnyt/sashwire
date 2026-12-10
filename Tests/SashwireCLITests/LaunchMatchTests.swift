import SashwireCore
import Testing

@testable import SashwireCLI

@Suite("Launch matching")
struct LaunchMatchTests {
    // Two copies of Xcode share a name; their file names tell them apart.
    private static let xcode = AppFixtures.installed("Xcode", "Xcode.app")
    private static let xcodeBeta = AppFixtures.installed("Xcode", "Xcode-beta.app")
    private static let notes = AppFixtures.installed("Notes", "Notes.app")

    // "Code" is named apart from its file name, and "Codex" starts with it.
    private static let code = AppFixtures.installed("Code", "Visual Studio Code.app")
    private static let codex = AppFixtures.installed("Codex", "Codex.app")

    @Test("an exact file name wins over a shared name")
    func fileNameFirst() {
        let apps = [Self.xcode, Self.xcodeBeta]

        #expect(LaunchMatch.match("Xcode", in: apps) == .found(Self.xcode))
        #expect(LaunchMatch.match("xcode-beta", in: apps) == .found(Self.xcodeBeta))
    }

    @Test("an exact name, then a unique prefix")
    func nameThenPrefix() {
        let apps = [Self.code, Self.codex, Self.notes]

        #expect(LaunchMatch.match("notes", in: apps) == .found(Self.notes))
        #expect(LaunchMatch.match("code", in: apps) == .found(Self.code))
        #expect(LaunchMatch.match("not", in: apps) == .found(Self.notes))
    }

    @Test("a prefix matches the file name too, .app included")
    func fileNamePrefix() {
        let apps = [Self.code, Self.xcode, Self.xcodeBeta]

        #expect(LaunchMatch.match("VISUAL", in: apps) == .found(Self.code))
        #expect(LaunchMatch.match("xcode.app", in: apps) == .found(Self.xcode))
    }

    @Test("a file name without .app is compared whole")
    func fileNameWithoutSuffix() {
        let tool = AppFixtures.installed("Helper", "Tool")
        let toolbox = AppFixtures.installed("Toolbox", "Toolbox.app")

        #expect(LaunchMatch.match("tool", in: [tool, toolbox]) == .found(tool))
    }

    @Test("several matches in one tier are ambiguous")
    func severalInTier() {
        let homeXcode = AppFixtures.installed("Xcode", "Xcode.app", in: .home)
        let insiders = AppFixtures.installed("Code", "Code - Insiders.app")

        #expect(
            LaunchMatch.match("xcode", in: [Self.xcode, homeXcode])
                == .several([Self.xcode, homeXcode])
        )
        #expect(
            LaunchMatch.match("code", in: [Self.code, insiders]) == .several([Self.code, insiders])
        )
        #expect(
            LaunchMatch.match("xc", in: [Self.xcode, Self.notes, Self.xcodeBeta])
                == .several([Self.xcode, Self.xcodeBeta])
        )
    }

    @Test("an app matching by name and by file name is a candidate once")
    func candidateOnce() {
        #expect(
            LaunchMatch.match("x", in: [Self.xcode, Self.xcodeBeta])
                == .several([Self.xcode, Self.xcodeBeta])
        )
    }

    @Test("no match in any tier is no match")
    func noMatch() {
        #expect(LaunchMatch.match("zzz", in: [Self.xcode, Self.notes]) == .noMatch)
        #expect(LaunchMatch.match("notes", in: []) == .noMatch)
    }
}
