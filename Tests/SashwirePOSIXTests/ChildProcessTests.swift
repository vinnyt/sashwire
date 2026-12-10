import Foundation
import Testing

@testable import SashwirePOSIX

// The children here run /usr/bin/true and friends, /bin/test and /bin/sh
// with short scripts: nothing that loads the machine.
@Suite("Child process", .timeLimit(.minutes(1)))
struct ChildProcessTests {
    // The lowest descriptor number a test's extra descriptor gets: far above
    // the three a child keeps, and above anything its loader opens.
    private static let highDescriptor: Int32 = 200

    // The status a shell script dies with when it sends itself SIGUSR2.
    private static let killedBySIGUSR2 = 128 + SIGUSR2

    // A script that sends itself SIGUSR2, then exits 0 if it is still alive.
    private static let killSelf = ["/bin/sh", "-c", "kill -USR2 $$; exit 0"]

    @Test(
        "a program's exit status is returned",
        arguments: [
            (["/usr/bin/true"], 0),
            (["/usr/bin/false"], 1),
            (["/bin/sh", "-c", "exit 7"], 7),
        ] as [([String], Int32)]
    )
    func exitStatus(command: [String], status: Int32) async {
        #expect(await ChildProcess.run(command) == status)
    }

    @Test("a program a signal ends gives 128 plus the signal's number")
    func signalledStatus() async {
        #expect(await ChildProcess.run(["/bin/sh", "-c", "kill -TERM $$"]) == 128 + SIGTERM)
    }

    @Test(
        "a program that can't be started gives the unrunnable status",
        arguments: [["/nonexistent/sashwire-test-program"], []]
    )
    func unrunnable(command: [String]) async {
        #expect(await ChildProcess.run(command) == ChildProcess.unrunnableStatus)
    }

    @Test("standard input, output and error are /dev/null")
    func standardDescriptorsAreNull() async {
        let script = (0...2).map { "[ /dev/fd/\($0) -ef /dev/null ]" }.joined(separator: " && ")

        #expect(await ChildProcess.run(["/bin/sh", "-c", script]) == 0)
    }

    @Test("a descriptor that isn't close-on-exec stays out of the child")
    func otherDescriptorsStayOut() async throws {
        let null = open("/dev/null", O_RDONLY)
        try #require(null >= 0)
        defer { close(null) }
        // F_DUPFD clears close-on-exec on the copy.
        let inheritable = fcntl(null, F_DUPFD, Self.highDescriptor)
        try #require(inheritable >= Self.highDescriptor)
        defer { close(inheritable) }
        try #require(fcntl(inheritable, F_GETFD) & FD_CLOEXEC == 0)

        #expect(await ChildProcess.run(["/bin/test", "-e", "/dev/fd/0"]) == 0)
        #expect(await ChildProcess.run(["/bin/test", "-e", "/dev/fd/\(inheritable)"]) == 1)
    }

    @Test("a signal this process ignores has its default action in the child")
    func signalsStartDefault() async throws {
        var ignoring = sigaction()
        ignoring.__sigaction_u.__sa_handler = SIG_IGN
        let replaced = try replaceDisposition(of: SIGUSR2, with: ignoring)
        defer { restoreDisposition(of: SIGUSR2, to: replaced) }

        #expect(await ChildProcess.run(Self.killSelf) == Self.killedBySIGUSR2)
    }

    @Test("a signal the calling thread blocks isn't blocked in the child")
    func signalMaskStartsEmpty() throws {
        var blocking = sigset_t()
        sigemptyset(&blocking)
        sigaddset(&blocking, SIGUSR2)
        var previous = sigset_t()
        try #require(pthread_sigmask(SIG_BLOCK, &blocking, &previous) == 0)
        defer { pthread_sigmask(SIG_SETMASK, &previous, nil) }

        // Synchronous, so the child is started on this thread, with its mask.
        #expect(ChildProcess.runWaiting(Self.killSelf) == Self.killedBySIGUSR2)
    }

    @Test(
        "a wait status decodes as a shell reports it",
        arguments: [(0x0000, 0), (0x0300, 3), (0xFF00, 255), (0x000F, 143), (0x008F, 143)]
            as [(Int32, Int32)]
    )
    func waitStatus(raw: Int32, status: Int32) {
        // 0x008F: SIGTERM with the core-dump bit set.
        #expect(ChildProcess.exitStatus(decoding: raw) == status)
    }
}
