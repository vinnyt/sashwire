import Foundation
import SashwireTestSupport
import Testing

@testable import SashwireAppCore

private let now = Date(timeIntervalSince1970: 1_000_000)

// What the update found is waiting in the menu, and what the person's
// choice in Sparkle's window remembers.
@MainActor
@Suite("Update prompts")
struct UpdatePromptsTests {
    let memory = FakeUpdateReminderMemory()
    let prompts: UpdatePrompts

    init() {
        prompts = UpdatePrompts(memory: memory, now: { now })
    }

    @Test("a found update waits in the menu until none is found")
    func waiting() {
        prompts.found("0.2.1")
        #expect(prompts.waitingVersion == "0.2.1")

        prompts.noneFound()
        #expect(prompts.waitingVersion == nil)
    }

    @Test("Later remembers the version and the time")
    func later() {
        prompts.chose(.later, version: "0.2.1")

        #expect(memory.putOff() == PutOffUpdate(version: "0.2.1", date: now))
        #expect(!prompts.shouldShow("0.2.1", check: .background))
        #expect(prompts.shouldShow("0.2.1", check: .fromMenu))
    }

    @Test("Later keeps the update waiting in the menu")
    func laterKeepsWaiting() {
        prompts.found("0.2.1")

        prompts.chose(.later, version: "0.2.1")

        #expect(prompts.waitingVersion == "0.2.1")
    }

    @Test("Install and Skip forget what was put off", arguments: [UpdateChoice.install, .skip])
    func forget(choice: UpdateChoice) {
        prompts.found("0.2.1")
        prompts.chose(.later, version: "0.2.1")

        prompts.chose(choice, version: "0.2.1")

        #expect(memory.putOff() == nil)
        #expect(prompts.waitingVersion == nil)
    }

    // So the window doesn't come back with the next 5-minute check.
    @Test("a cancelled download counts as Remind Me Later")
    func cancelledDownload() {
        prompts.found("0.2.1")
        prompts.chose(.install, version: "0.2.1")

        prompts.cancelledDownload()

        #expect(memory.putOff() == PutOffUpdate(version: "0.2.1", date: now))
        #expect(!prompts.shouldShow("0.2.1", check: .background))
        #expect(prompts.waitingVersion == "0.2.1")
    }

    @Test(
        "a cancelled download after any other choice changes nothing",
        arguments: [UpdateChoice.later, .skip])
    func cancelledDownloadWithoutInstall(choice: UpdateChoice) {
        prompts.chose(.install, version: "0.2.1")
        prompts.chose(choice, version: "0.2.2")
        let before = memory.putOff()

        prompts.cancelledDownload()

        #expect(memory.putOff() == before)
    }

    @Test("a put-off update stays quiet after a relaunch")
    func relaunch() {
        prompts.chose(.later, version: "0.2.1")

        let relaunched = UpdatePrompts(memory: memory, now: { now + 3_600 })

        #expect(!relaunched.shouldShow("0.2.1", check: .background))
    }
}
