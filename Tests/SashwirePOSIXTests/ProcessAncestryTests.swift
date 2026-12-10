import Foundation
import Testing

@testable import SashwirePOSIX

// An entry for `pid`, child of `parentPID`, started at `started`
// microseconds. The other fields don't affect the walk.
private func entry(_ pid: Int32, parent parentPID: Int32, started: Int64) -> ProcessEntry {
    ProcessEntry(
        pid: pid,
        parentPID: parentPID,
        name: "test",
        path: nil,
        uid: 501,
        startMicroseconds: started
    )
}

// A process table in memory. Looking up a PID it lacks throws ESRCH, as
// the kernel does.
private struct ProcessTable {
    private let entries: [Int32: ProcessEntry]

    init(_ entries: [ProcessEntry]) {
        self.entries = Dictionary(uniqueKeysWithValues: entries.map { ($0.pid, $0) })
    }

    func lookup(_ pid: Int32) throws(SystemError) -> ProcessEntry {
        guard let found = entries[pid] else {
            throw SystemError(call: "sysctl", code: ESRCH)
        }

        return found
    }
}

@Suite("Process ancestry walk")
struct ProcessAncestryWalkTests {
    @Test("the walk ends at launchd, whose parent is the kernel")
    func walkStopsAfterLaunchd() throws {
        let table = ProcessTable([
            entry(300, parent: 200, started: 300),
            entry(200, parent: 1, started: 200),
            entry(1, parent: 0, started: 1),
        ])

        let ancestors = try ProcessAncestry.walk(from: 300, lookup: table.lookup)

        #expect(ancestors == [try table.lookup(200), try table.lookup(1)])
    }

    @Test("the walk stops when a parent was already seen")
    func walkStopsOnCycle() throws {
        let table = ProcessTable([
            entry(5, parent: 6, started: 10),
            entry(6, parent: 5, started: 5),
        ])

        let ancestors = try ProcessAncestry.walk(from: 5, lookup: table.lookup)

        #expect(ancestors == [try table.lookup(6)])
    }

    @Test("the walk returns at most maxDepth ancestors")
    func walkCapsDepth() throws {
        // 100 → 99 → … → 1 → 0, each parent older than its child.
        let table = ProcessTable((1...100).map { entry($0, parent: $0 - 1, started: Int64($0)) })

        let ancestors = try ProcessAncestry.walk(from: 100, lookup: table.lookup)

        #expect(ancestors.count == ProcessAncestry.maxDepth)
        #expect(ancestors.first?.pid == 99)
    }

    @Test("a failed lookup ends the walk with its error")
    func walkPropagatesLookupError() {
        let table = ProcessTable([
            entry(300, parent: 200, started: 300),
            entry(1, parent: 0, started: 1),
        ])

        #expect(throws: SystemError(call: "sysctl", code: ESRCH)) {
            try ProcessAncestry.walk(from: 300, lookup: table.lookup)
        }
    }

    @Test(
        "the walk stops before an ancestor that started after its child",
        arguments: [
            // The parent's PID was reused by a newer process.
            ([entry(300, parent: 200, started: 100), entry(200, parent: 1, started: 150)], []),
            // The grandparent's PID was reused by a newer process.
            (
                [
                    entry(300, parent: 200, started: 100),
                    entry(200, parent: 1, started: 50),
                    entry(1, parent: 0, started: 120),
                ],
                [200]
            ),
        ] as [([ProcessEntry], [Int32])]
    )
    func walkStopsAtYoungerAncestor(entries: [ProcessEntry], expected: [Int32]) throws {
        let table = ProcessTable(entries)

        let ancestors = try ProcessAncestry.walk(from: 300, lookup: table.lookup)

        #expect(ancestors.map(\.pid) == expected)
    }

    @Test("an ancestor that started at the same moment as its child is kept")
    func walkAcceptsEqualStartTimes() throws {
        let table = ProcessTable([
            entry(300, parent: 200, started: 100),
            entry(200, parent: 1, started: 100),
            entry(1, parent: 0, started: 100),
        ])

        let ancestors = try ProcessAncestry.walk(from: 300, lookup: table.lookup)

        #expect(ancestors.map(\.pid) == [200, 1])
    }

    @Test(
        "the walk throws when the peer's parent or start time changed during it",
        arguments: [
            entry(300, parent: 1, started: 300),
            entry(300, parent: 200, started: 301),
        ]
    )
    func walkRejectsChangedPeer(changed: ProcessEntry) {
        let table = ProcessTable([
            entry(300, parent: 200, started: 300),
            entry(200, parent: 1, started: 200),
            entry(1, parent: 0, started: 1),
        ])
        var peerReads = 0

        #expect(throws: SystemError(call: ProcessAncestry.changedCall, code: EAGAIN)) {
            try ProcessAncestry.walk(from: 300) { (pid: Int32) throws(SystemError) in
                guard pid == 300 else {
                    return try table.lookup(pid)
                }

                peerReads += 1
                return peerReads == 1 ? try table.lookup(pid) : changed
            }
        }
    }

    @Test("the walk throws when an ancestor's parent exited during it")
    func walkRejectsReparentedAncestor() {
        // 100 exited and its PID went to a process that looks older than
        // 200, as after the clock stepped back. Only 200's second read,
        // now naming launchd as its parent, shows the exit.
        let table = ProcessTable([
            entry(300, parent: 200, started: 300),
            entry(200, parent: 100, started: 200),
            entry(100, parent: 1, started: 50),
            entry(1, parent: 0, started: 1),
        ])
        var middleReads = 0

        #expect(throws: SystemError(call: ProcessAncestry.changedCall, code: EAGAIN)) {
            try ProcessAncestry.walk(from: 300) { (pid: Int32) throws(SystemError) in
                guard pid == 200 else {
                    return try table.lookup(pid)
                }

                middleReads += 1
                return middleReads == 1
                    ? try table.lookup(pid) : entry(200, parent: 1, started: 200)
            }
        }
    }

    @Test("the walk re-reads each child after its parent, the deepest first and the start last")
    func walkRechecksDeepestFirst() throws {
        let table = ProcessTable([
            entry(300, parent: 200, started: 300),
            entry(200, parent: 100, started: 200),
            entry(100, parent: 1, started: 100),
            entry(1, parent: 0, started: 1),
        ])
        var reads: [Int32] = []

        _ = try ProcessAncestry.walk(from: 300) { (pid: Int32) throws(SystemError) in
            reads.append(pid)
            return try table.lookup(pid)
        }

        #expect(reads == [300, 200, 100, 1, 100, 200, 300])
    }

    @Test("the walk throws when a lookup returns another process than the one asked for")
    func walkRejectsWrongProcess() {
        let table = ProcessTable([
            entry(300, parent: 200, started: 300),
            entry(999, parent: 1, started: 100),
            entry(1, parent: 0, started: 1),
        ])

        #expect(throws: SystemError(call: ProcessAncestry.changedCall, code: ESRCH)) {
            try ProcessAncestry.walk(from: 300) { (pid: Int32) throws(SystemError) in
                try table.lookup(pid == 200 ? 999 : pid)
            }
        }
    }
}

@Suite("Process lookup", .timeLimit(.minutes(1)))
struct ProcessLookupTests {
    @Test("this process's ancestors run from its parent up to launchd")
    func ancestorsOfSelf() throws {
        let ancestors = try ProcessAncestry.ancestors(of: getpid())

        let first = try #require(ancestors.first)
        #expect(first.pid == getppid())
        #expect(first.uid == getuid())

        let last = try #require(ancestors.last)
        #expect(last.pid == 1)
        #expect(last.path == "/sbin/launchd")
        #expect(last.uid == 0)
    }

    @Test("this process started in the past, and after launchd")
    func startTimesAreReal() throws {
        let now = Int64(Date().timeIntervalSince1970 * 1_000_000)

        let started = try ProcessAncestry.lookup(getpid()).startMicroseconds
        let launchdStarted = try ProcessAncestry.lookup(1).startMicroseconds

        #expect(started > 0)
        #expect(started <= now)
        #expect(launchdStarted > 0)
        #expect(launchdStarted < started)
    }

    @Test("looking this process up reports its PID, parent and real UID")
    func lookupSelf() throws {
        let found = try ProcessAncestry.lookup(getpid())

        #expect(found.pid == getpid())
        #expect(found.parentPID == getppid())
        #expect(found.uid == getuid())
    }

    @Test("a PID no process has throws ESRCH")
    func unknownPIDThrows() {
        #expect(throws: SystemError(call: "sysctl", code: ESRCH)) {
            try ProcessAncestry.lookup(Int32.max)
        }
    }

    @Test("a process whose path can't be read has a nil path")
    func unreadablePathIsNil() throws {
        // PID 0 is the kernel, which has no executable file.
        let kernel = try ProcessAncestry.lookup(0)

        #expect(kernel.pid == 0)
        #expect(kernel.path == nil)
    }

    @Test("a process that changed while its path was read throws")
    func lookupRejectsEntryChangedAroundPath() {
        var reads = 0

        #expect(throws: SystemError(call: ProcessAncestry.changedCall, code: EAGAIN)) {
            try ProcessAncestry.consistentEntry(
                of: 300,
                read: { (pid: Int32) throws(SystemError) in
                    reads += 1
                    return entry(pid, parent: 200, started: Int64(reads))
                },
                readPath: { _ in "/usr/libexec/sshd-session" }
            )
        }
    }

    @Test("a lookup reads the path between two reads of the process")
    func lookupReadsPathBetweenReads() throws {
        var calls: [String] = []

        _ = try ProcessAncestry.consistentEntry(
            of: 300,
            read: { (pid: Int32) throws(SystemError) in
                calls.append("read")
                return entry(pid, parent: 200, started: 100)
            },
            readPath: { _ in
                calls.append("path")
                return nil
            }
        )

        #expect(calls == ["read", "path", "read"])
    }

    @Test("a process unchanged around the path read gets that path")
    func lookupKeepsPathOfUnchangedEntry() throws {
        let found = try ProcessAncestry.consistentEntry(
            of: 300,
            read: { (pid: Int32) throws(SystemError) in entry(pid, parent: 200, started: 100) },
            readPath: { _ in "/bin/zsh" }
        )

        #expect(found.path == "/bin/zsh")
        #expect(found.startMicroseconds == 100)
    }
}
