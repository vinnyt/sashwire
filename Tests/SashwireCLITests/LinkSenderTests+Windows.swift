import SashwireCore
import SashwireTestSupport
import Testing

@testable import SashwireCLI

private typealias Sender = LinkSenderTests

extension LinkSenderTests {
    // One resize waits per window, and none goes ahead of its window's
    // show or hide. Message 0 is sent and held, so the rest wait.
    @Suite("Link sender: a resize per window", .timeLimit(.minutes(1)))
    struct Windows {
        @Test("resizes of two windows both wait, and go in the order queued")
        func twoWindows() async throws {
            let (sender, fake) = Sender.sender(.heldAfter(0))
            await sender.queue(Sender.message(0))
            await fake.waitForAttempted { $0.count == 1 }

            for message in [Sender.resize(100, window: 41), Sender.resize(200, window: 42)] {
                await sender.queue(message)
            }
            let waitingCount = await sender.waitingCount
            try #require(waitingCount == 2)
            fake.releaseSends()
            await fake.waitForSent { $0.count == 3 }

            #expect(
                fake.sent == [
                    Sender.message(0), Sender.resize(100, window: 41),
                    Sender.resize(200, window: 42),
                ])
        }

        @Test("a newer resize replaces only its own window's waiting one")
        func replacesOwn() async throws {
            let (sender, fake) = Sender.sender(.heldAfter(0))
            await sender.queue(Sender.message(0))
            await fake.waitForAttempted { $0.count == 1 }

            let resizes = [
                Sender.resize(100, window: 41), Sender.resize(200, window: 42),
                Sender.resize(300, window: 41),
            ]
            for message in resizes {
                await sender.queue(message)
            }
            let waitingCount = await sender.waitingCount
            try #require(waitingCount == 2)
            fake.releaseSends()
            await fake.waitForSent { $0.count == 3 }

            #expect(
                fake.sent == [
                    Sender.message(0), Sender.resize(300, window: 41),
                    Sender.resize(200, window: 42),
                ])
        }

        // In 1.1 the newer resize took the older one's place, ahead of the
        // hide and show, and the app was left at the older size.
        @Test("a resize never goes ahead of its window's hide or show queued before it")
        func behindShowAndHide() async throws {
            let (sender, fake) = Sender.sender(.heldAfter(0))
            await sender.queue(Sender.message(0))
            await fake.waitForAttempted { $0.count == 1 }

            let shown = Message.show(PaneSize(windowID: 42, pixelWidth: 150, pixelHeight: 460))
            for message in [Sender.resize(100), .hide(windowID: 42), shown, Sender.resize(200)] {
                await sender.queue(message)
            }
            let waitingCount = await sender.waitingCount
            try #require(waitingCount == 4)
            fake.releaseSends()
            await fake.waitForSent { $0.count == 5 }

            #expect(
                fake.sent == [
                    Sender.message(0), Sender.resize(100), .hide(windowID: 42), shown,
                    Sender.resize(200),
                ])
        }

        // As above, with no show after the hide.
        @Test("a resize never goes ahead of its window's hide alone")
        func behindHide() async throws {
            let (sender, fake) = Sender.sender(.heldAfter(0))
            await sender.queue(Sender.message(0))
            await fake.waitForAttempted { $0.count == 1 }

            for message in [Sender.resize(100), .hide(windowID: 42), Sender.resize(200)] {
                await sender.queue(message)
            }
            let waitingCount = await sender.waitingCount
            try #require(waitingCount == 3)
            fake.releaseSends()
            await fake.waitForSent { $0.count == 4 }

            #expect(
                fake.sent == [
                    Sender.message(0), Sender.resize(100), .hide(windowID: 42), Sender.resize(200),
                ])
        }

        // Only a show or hide after the waiting resize keeps it: one before
        // it went ahead of it anyway.
        @Test("a show queued before its window's waiting resize doesn't keep it")
        func afterShow() async throws {
            let (sender, fake) = Sender.sender(.heldAfter(0))
            await sender.queue(Sender.message(0))
            await fake.waitForAttempted { $0.count == 1 }

            let shown = Message.show(PaneSize(windowID: 42, pixelWidth: 150, pixelHeight: 460))
            for message in [shown, Sender.resize(100), Sender.resize(200)] {
                await sender.queue(message)
            }
            let waitingCount = await sender.waitingCount
            try #require(waitingCount == 2)
            fake.releaseSends()
            await fake.waitForSent { $0.count == 3 }

            #expect(fake.sent == [Sender.message(0), shown, Sender.resize(200)])
        }

        // Only that window's show or hide keeps its waiting resize.
        @Test("another window's hide doesn't keep a window's waiting resize")
        func otherHide() async throws {
            let (sender, fake) = Sender.sender(.heldAfter(0))
            await sender.queue(Sender.message(0))
            await fake.waitForAttempted { $0.count == 1 }

            let messages = [
                Sender.resize(100, window: 42), .hide(windowID: 41), Sender.resize(200, window: 42),
            ]
            for message in messages {
                await sender.queue(message)
            }
            let waitingCount = await sender.waitingCount
            try #require(waitingCount == 2)
            fake.releaseSends()
            await fake.waitForSent { $0.count == 3 }

            #expect(
                fake.sent == [
                    Sender.message(0), Sender.resize(200, window: 42), .hide(windowID: 41),
                ])
        }
    }
}
