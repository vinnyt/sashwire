import SashwireCore
import SashwireTestSupport
import Synchronization
import Testing

@testable import SashwireAppCore

@Suite("Active shares")
struct ShareRegistryTests {
    // Every list the registry reported, in order.
    private final class ChangeLog: Sendable {
        private let lists = Mutex<[[Share]]>([])

        var reported: [[Share]] {
            lists.withLock { $0 }
        }

        func record(_ shares: [Share]) {
            lists.withLock { $0.append(shares) }
        }
    }

    @Test("adding a share reports the shares")
    func addReports() async {
        let log = ChangeLog()
        let registry = ShareRegistry(onChange: log.record)

        let id = await registry.add(
            appName: "Safari", windowTitle: "GitHub", sshClient: .reported("10.0.0.12"),
            onStop: { _ in })

        let share = Share(
            id: id, appName: "Safari", windowTitle: "GitHub", sshClient: .reported("10.0.0.12"))
        #expect(log.reported == [[share]])
        #expect(await registry.current() == [share])
    }

    @Test("a share keeps where its window came from")
    func addKeepsOrigin() async {
        let registry = ShareRegistry(onChange: { _ in })

        _ = await registry.add(
            appName: "Notes", windowTitle: "Groceries", sshClient: .reported(nil),
            origin: .dock, onStop: { _ in })

        #expect(await registry.current().first?.origin == .dock)
    }

    @Test("removing a share reports the rest")
    func removeReports() async {
        let log = ChangeLog()
        let registry = ShareRegistry(onChange: log.record)
        let id = await registry.add(
            appName: "Safari", windowTitle: "GitHub", sshClient: .reported(nil), onStop: { _ in })

        await registry.remove(id)

        #expect(log.reported.last == [])
        #expect(await registry.current().isEmpty)
    }

    @Test("removing an unknown share changes and reports nothing")
    func removeUnknown() async {
        let log = ChangeLog()
        let registry = ShareRegistry(onChange: log.record)
        let id = await registry.add(
            appName: "Safari", windowTitle: "GitHub", sshClient: .reported(nil), onStop: { _ in })

        await registry.remove(id + 1)

        #expect(log.reported.count == 1)
        #expect(await registry.current().map(\.id) == [id])
    }

    @Test("every share gets its own id, and shares are listed in the order added")
    func uniqueIDs() async {
        let registry = ShareRegistry(onChange: { _ in })

        let first = await registry.add(
            appName: "Safari", windowTitle: "GitHub", sshClient: .reported(nil), onStop: { _ in })
        let second = await registry.add(
            appName: "Notes", windowTitle: "Groceries", sshClient: .reported(nil), onStop: { _ in })

        #expect(first != second)
        #expect(await registry.current().map(\.id) == [first, second])
    }

    // MARK: - Stopping every share

    // The stoppers here only record: removing its share is the stopper's
    // job, so the registry changes nothing itself.
    @Test("stopAll hands each share's stopper the reason's reply")
    func stopAllHandsReply() async {
        let replies = WaitableList<ErrorReply>()
        let log = ChangeLog()
        let registry = ShareRegistry(onChange: log.record)
        _ = await registry.add(
            appName: "Safari", windowTitle: "GitHub", sshClient: .reported(nil),
            onStop: replies.append)
        _ = await registry.add(
            appName: "Notes", windowTitle: "Groceries", sshClient: .reported(nil),
            onStop: replies.append)
        let viewingReplies = WaitableList<ErrorReply>()
        let viewing = ShareRegistry(onChange: { _ in })
        _ = await viewing.add(
            appName: "Safari", windowTitle: "GitHub", sshClient: .reported(nil),
            onStop: viewingReplies.append)

        await registry.stopAll(.stoppedAtMac)
        await viewing.stopAll(.remoteViewingOff)

        #expect(replies.elements == [SessionReplies.stoppedAtMac, SessionReplies.stoppedAtMac])
        #expect(viewingReplies.elements == [SessionReplies.remoteViewingOff])
        #expect(log.reported.count == 2)
    }

    // A share removed before the stop isn't shared: its stopper is never
    // called, and nothing is reported.
    @Test("stopAll with nothing shared does nothing")
    func stopAllNothingShared() async {
        let replies = WaitableList<ErrorReply>()
        let log = ChangeLog()
        let empty = ShareRegistry(onChange: log.record)
        let emptied = ShareRegistry(onChange: { _ in })
        let id = await emptied.add(
            appName: "Safari", windowTitle: "GitHub", sshClient: .reported(nil),
            onStop: replies.append)
        await emptied.remove(id)

        await empty.stopAll(.stoppedAtMac)
        await emptied.stopAll(.stoppedAtMac)

        #expect(log.reported.isEmpty)
        #expect(await empty.current().isEmpty)
        #expect(replies.elements.isEmpty)
    }
}
