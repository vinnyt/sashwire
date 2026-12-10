import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

extension AboutControllerTests {
    // What a launch remembers when no version is remembered yet: 0.1.0
    // never wrote one. An earlier launch's login item offer, or setup's
    // record saved by an earlier launch, tells an update from 0.1.0, which
    // About celebrates, from a fresh install, which it never does.
    @MainActor
    @Suite("About controller at launch", .timeLimit(.minutes(1)))
    struct Launch {
        @Test("after an update from 0.1.0, the first About open celebrates once")
        func updateFromBeforeAbout() throws {
            let rig = Rig(lastSeen: nil, loginItem: Rig.offered())

            rig.controller.launched()
            rig.controller.open()
            rig.window.send(.closed)
            rig.controller.open()

            let first = try #require(rig.window.presented.first)
            #expect(first.notice == "Updated to 0.2.0")
            #expect(rig.bursts == 1)
            #expect(rig.window.presented.last?.notice == nil)
            #expect(rig.memory.remembered == ["0.1.0", "0.2.0"])
        }

        // 0.1.0 saved setup's record whenever its window opened or closed,
        // even when the record it saved is the fresh one.
        @Test(
            "setup's record left by an earlier launch also marks an update from 0.1.0",
            arguments: [
                SetupRecord.fresh,
                SetupRecord(deferred: [], progress: .inProgress, awaiting: [.screenRecording]),
                SetupRecord(deferred: [.remoteLogin], progress: .idle, awaiting: []),
            ]
        )
        func updateFromSetupMemory(record: SetupRecord) throws {
            let rig = Rig(lastSeen: nil, setup: FakeSetupMemory(record))

            rig.controller.launched()
            rig.controller.open()

            let page = try #require(rig.window.presented.first)
            #expect(page.notice == "Updated to 0.2.0")
            #expect(rig.memory.remembered == ["0.1.0", "0.2.0"])
        }

        @Test("a fresh install remembers its version, so About never celebrates")
        func freshInstall() throws {
            let rig = Rig(lastSeen: nil)

            rig.controller.launched()
            rig.controller.open()

            let page = try #require(rig.window.presented.first)
            #expect(page.notice == nil)
            #expect(rig.bursts == 0)
            #expect(rig.memory.remembered == ["0.2.0"])
        }

        @Test(
            "a remembered version is left as it is",
            arguments: ["0.1.0", "0.2.0", "0.3.0"]
        )
        func rememberedVersionUnchanged(lastSeen: String) {
            for loginItem in [FakeLoginItemMemory(), Rig.offered()] {
                let rig = Rig(lastSeen: lastSeen, loginItem: loginItem)

                rig.controller.launched()

                #expect(rig.memory.remembered == [])
                #expect(rig.memory.lastSeenVersion() == lastSeen)
            }
        }

        @Test("a launch never builds or shows the window")
        func launchShowsNothing() {
            let rig = Rig(lastSeen: nil, loginItem: Rig.offered())

            rig.controller.launched()

            #expect(rig.maker.made == 0)
            #expect(rig.window.presented == [])
            #expect(rig.window.forwardCount == 0)
        }

        @Test("outside a bundle, a fresh launch remembers Sashwire's own release")
        func freshOutsideABundle() {
            let rig = Rig(version: nil, lastSeen: nil)

            rig.controller.launched()

            #expect(rig.memory.remembered == [SashwireVersion.release])
        }
    }
}
