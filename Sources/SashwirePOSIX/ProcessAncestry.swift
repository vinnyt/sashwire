import Foundation

/// One process, as the kernel reported it.
public struct ProcessEntry: Equatable, Sendable {
    /// Its process ID.
    public let pid: Int32

    /// Its parent's process ID; 0, the kernel, for launchd.
    public let parentPID: Int32

    /// Its short command name, for diagnostics only. The process picks it,
    /// so never decide anything by it, and never log it beside anything
    /// another app controls.
    public let name: String

    /// Its executable's path, or nil when that can't be read.
    public let path: String?

    /// Its real user ID.
    public let uid: UInt32

    /// When it started, in microseconds since 1970 by the wall clock.
    public let startMicroseconds: Int64

    // This entry with `path` as its path.
    func with(path: String?) -> ProcessEntry {
        ProcessEntry(
            pid: pid,
            parentPID: parentPID,
            name: name,
            path: path,
            uid: uid,
            startMicroseconds: startMicroseconds
        )
    }
}

/// A process's chain of parents, read from the kernel.
///
/// PIDs are reused, so a PID read a moment ago may name another process
/// now. After the walk, every child whose parent was kept is read again and
/// must still name that parent, which shows the parent read was its real
/// parent, as long as a parent PID changes only when the parent exits.
/// Known limit: a debugger detaching (`PT_DETACH`) hands a process back to
/// its original parent by plain PID, so a program that may debug the
/// owner's processes can forge a parent link. Before the re-read, the walk
/// drops a parent that started after its child. Each entry's path was read
/// while the entry stayed unchanged.
public enum ProcessAncestry {
    /// The most ancestors a walk returns.
    public static let maxDepth = 64

    /// The `call` of the errors a walk or lookup throws for a process that
    /// changed while being read (`EAGAIN`; reading again may succeed), or a
    /// lookup that returned another process than the one asked for
    /// (`ESRCH`).
    public static let changedCall = "ancestry"

    // launchd's parent, where every chain ends: the kernel.
    private static let kernelPID: Int32 = 0

    // proc_pidpath's buffer size, PROC_PIDPATHINFO_MAXSIZE, which Swift
    // doesn't import.
    private static let pathBufferSize = 4 * Int(MAXPATHLEN)

    private static let microsecondsPerSecond: Int64 = 1_000_000

    /// The ancestors of `pid`, nearest first, read with `lookup`. Stops at
    /// launchd, at a PID already seen, after `maxDepth` ancestors, or
    /// before an ancestor that started after its child. Throws
    /// `changedCall` with `EAGAIN` if a process whose parent was kept, `pid`
    /// included, changed its parent or start time during the walk, with
    /// `ESRCH` if `lookup` returns another process than the one asked for,
    /// and any error `lookup` throws.
    ///
    /// The result describes the process that holds an audit token only if
    /// the caller checks that token after the walk: `pid` may have exited
    /// and been reused before it.
    public static func walk(
        from pid: Int32,
        lookup: (Int32) throws(SystemError) -> ProcessEntry
    ) throws(SystemError) -> [ProcessEntry] {
        let start = try entry(pid, from: lookup)
        let ancestors = try parents(of: start, lookup: lookup)
        try recheck([start] + ancestors.dropLast(), lookup: lookup)
        return ancestors
    }

    /// `pid` as the kernel reports it now. Throws `sysctl` with `ESRCH`
    /// when no process has `pid`, and `changedCall` with `EAGAIN` when the
    /// process changed while being read.
    public static func lookup(_ pid: Int32) throws(SystemError) -> ProcessEntry {
        try consistentEntry(of: pid, read: kernelEntry, readPath: executablePath)
    }

    /// The ancestors of `pid` in the kernel's process table: `walk` with
    /// `lookup`. They are the peer's only if the caller checks the peer's
    /// audit token after this returns, as code signing does.
    public static func ancestors(of pid: Int32) throws(SystemError) -> [ProcessEntry] {
        try walk(from: pid, lookup: lookup)
    }

    // `start`'s parents, nearest first, up to the first stop `walk` names.
    private static func parents(
        of start: ProcessEntry,
        lookup: (Int32) throws(SystemError) -> ProcessEntry
    ) throws(SystemError) -> [ProcessEntry] {
        var ancestors: [ProcessEntry] = []
        var seen: Set<Int32> = [start.pid]
        var child = start
        while ancestors.count < maxDepth, child.parentPID != kernelPID,
            !seen.contains(child.parentPID)
        {
            let parent = try entry(child.parentPID, from: lookup)

            // The child's real parent exited and its PID now names a newer
            // process. A second layer only: it trusts the wall clock.
            guard parent.startMicroseconds <= child.startMicroseconds else {
                break
            }

            ancestors.append(parent)
            seen.insert(parent.pid)
            child = parent
        }
        return ancestors
    }

    // Reads each of `children`, whose parents were kept, again: the deepest
    // first and the start last. Throws `changedCall` with EAGAIN if one's
    // parent or start time changed.
    //
    // When a process exits, XNU reparents its children to launchd before
    // its PID can be reaped and reused. So a child that names the same
    // parent before and after that parent was read shows the read found
    // its real parent, without trusting the clock. Re-reading the start
    // last shows its parent lived from the start's first read to the end,
    // so both reads of that parent were of it, and so on up the chain:
    //
    //   read start → P1 → P2 … Pn, then re-read Pn-1 … P1, start
    //
    // Known limit: that holds only while a parent PID changes only by that
    // reparenting. When a debugger detaches (PT_DETACH), XNU hands the
    // traced process back to its original parent by plain PID (p_oppid),
    // which may name another process by then. So a program running as the
    // owner that may debug other processes can forge a parent link.
    // Follow-up hardening: compare each child's parent unique ID
    // (p_puniqueid) with its parent's unique ID (p_uniqueid), read with
    // proc_pidinfo, which no PID reuse can fake.
    private static func recheck(
        _ children: [ProcessEntry],
        lookup: (Int32) throws(SystemError) -> ProcessEntry
    ) throws(SystemError) {
        for child in children.reversed() {
            let again = try entry(child.pid, from: lookup)
            guard again.parentPID == child.parentPID,
                again.startMicroseconds == child.startMicroseconds
            else {
                throw SystemError(call: changedCall, code: EAGAIN)
            }
        }
    }

    // `pid`'s entry from `lookup`; `changedCall` with ESRCH if it returns
    // another process.
    private static func entry(
        _ pid: Int32,
        from lookup: (Int32) throws(SystemError) -> ProcessEntry
    ) throws(SystemError) -> ProcessEntry {
        let found = try lookup(pid)
        guard found.pid == pid else {
            throw SystemError(call: changedCall, code: ESRCH)
        }

        return found
    }

    // `pid`'s entry from `read`, with the path `readPath` gives, read
    // between two `read`s. If the entry changed, the process exec'd, or
    // exited and its PID was reused, so the path may be another program's.
    static func consistentEntry(
        of pid: Int32,
        read: (Int32) throws(SystemError) -> ProcessEntry,
        readPath: (Int32) -> String?
    ) throws(SystemError) -> ProcessEntry {
        let before = try read(pid)
        let path = readPath(pid)
        guard try read(pid) == before else {
            throw SystemError(call: changedCall, code: EAGAIN)
        }

        return before.with(path: path)
    }

    // What sysctl reports for `pid`, without a path. sysctl succeeds with
    // no data for a PID that no process has; any other short record throws,
    // as its zeroed real user ID would read as root.
    private static func kernelEntry(_ pid: Int32) throws(SystemError) -> ProcessEntry {
        var query: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.size
        _ = try SystemCall.check(
            sysctl(&query, UInt32(query.count), &info, &size, nil, 0),
            "sysctl"
        )
        guard size > 0 else {
            throw SystemCall.failure("sysctl", code: ESRCH)
        }

        try SystemCall.checkSize(size, is: MemoryLayout<kinfo_proc>.size, "sysctl")

        let started = info.kp_proc.p_un.__p_starttime

        // Empty when the kernel cut the name inside a UTF-8 character.
        let name = withUnsafeBytes(of: info.kp_proc.p_comm) { bytes in
            String(validating: bytes.prefix { $0 != 0 }, as: UTF8.self) ?? ""
        }
        return ProcessEntry(
            pid: info.kp_proc.p_pid,
            parentPID: info.kp_eproc.e_ppid,
            name: name,
            path: nil,
            uid: info.kp_eproc.e_pcred.p_ruid,
            startMicroseconds: Int64(started.tv_sec) * microsecondsPerSecond
                + Int64(started.tv_usec)
        )
    }

    // `pid`'s executable path, or nil when it can't be read, as for the
    // kernel, or isn't UTF-8.
    private static func executablePath(_ pid: Int32) -> String? {
        var buffer = [UInt8](repeating: 0, count: pathBufferSize)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else {
            return nil
        }

        return String(validating: buffer.prefix(Int(length)), as: UTF8.self)
    }
}
