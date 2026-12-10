import SashwireTestSupport
import Testing

@testable import SashwireAppCore

// The keeper hears the share count after each change to the registry, in
// order, and must hold the display awake exactly while it is above zero.
@Suite("Awake keeper")
struct AwakeKeeperTests {
    // Gives `keeper` each of `counts` in order, as the registry's change
    // task does.
    private static func feed(_ keeper: AwakeKeeper, _ counts: [Int]) {
        for count in counts {
            keeper.sharesChanged(count: count)
        }
    }

    // The block is released at zero, not when the count merely drops.
    @Test("counts 1, 2, 1, 0 block once and unblock once")
    func blockOnceUnblockOnce() {
        let blocker = FakeSleepBlocker()
        let keeper = AwakeKeeper(blocker: blocker)

        Self.feed(keeper, [1, 2, 1])
        #expect(blocker.calls == [.block])

        keeper.sharesChanged(count: 0)
        #expect(blocker.calls == [.block, .unblock])
    }

    @Test("a count of zero at the start does nothing")
    func zeroAtStart() {
        let blocker = FakeSleepBlocker()
        let keeper = AwakeKeeper(blocker: blocker)

        Self.feed(keeper, [0, 0])

        #expect(blocker.calls.isEmpty)
    }

    // The retry holds: the next zero releases it.
    @Test("a failed block is tried again on the next change")
    func failedBlockRetried() {
        let blocker = FakeSleepBlocker(refusing: 1)
        let keeper = AwakeKeeper(blocker: blocker)

        keeper.sharesChanged(count: 1)
        #expect(blocker.calls == [.block])

        Self.feed(keeper, [2, 0])
        #expect(blocker.calls == [.block, .block, .unblock])
    }

    @Test("1, 0, 1 blocks twice")
    func blocksAgainAfterRelease() {
        let blocker = FakeSleepBlocker()
        let keeper = AwakeKeeper(blocker: blocker)

        Self.feed(keeper, [1, 0, 1])

        #expect(blocker.calls == [.block, .unblock, .block])
    }

    // Otherwise: nothing shared, a block macOS refused, a block already
    // released, or a second stop.
    @Test("stop unblocks a held block, and does nothing otherwise")
    func stopReleasesOnlyAHeldBlock() {
        let held = FakeSleepBlocker()
        let heldKeeper = AwakeKeeper(blocker: held)
        heldKeeper.sharesChanged(count: 1)
        heldKeeper.stop()
        heldKeeper.stop()

        let idle = FakeSleepBlocker()
        AwakeKeeper(blocker: idle).stop()

        let refused = FakeSleepBlocker(refusing: 1)
        let refusedKeeper = AwakeKeeper(blocker: refused)
        refusedKeeper.sharesChanged(count: 1)
        refusedKeeper.stop()

        let released = FakeSleepBlocker()
        let releasedKeeper = AwakeKeeper(blocker: released)
        Self.feed(releasedKeeper, [1, 0])
        releasedKeeper.stop()

        #expect(held.calls == [.block, .unblock])
        #expect(idle.calls.isEmpty)
        #expect(refused.calls == [.block])
        #expect(released.calls == [.block, .unblock])
    }

    // The app stops the keeper as it quits, while sessions are still
    // ending: a count that arrives then must not hold the display again.
    @Test("after stop, no count blocks again")
    func stopIsFinal() {
        let blocker = FakeSleepBlocker()
        let keeper = AwakeKeeper(blocker: blocker)
        keeper.sharesChanged(count: 1)

        keeper.stop()
        Self.feed(keeper, [2, 1, 0, 1])

        #expect(blocker.calls == [.block, .unblock])
    }
}
