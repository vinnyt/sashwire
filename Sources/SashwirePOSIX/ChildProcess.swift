import Foundation

/// Runs another program to completion, cut off from this process.
///
/// The child is started with `posix_spawn` rather than Foundation's
/// `Process`, because only its attributes can keep from the child what an
/// exec would otherwise hand down:
///
/// - `POSIX_SPAWN_CLOEXEC_DEFAULT`: only standard input, output and error
///   pass, and they are `/dev/null`. The child never inherits a socket or
///   the terminal, even a descriptor opened without close-on-exec.
/// - `POSIX_SPAWN_SETSIGDEF`, for every signal: a signal this process
///   ignores, as `SignalWatcher` does while watching, has its default
///   action in the child. An exec keeps ignored signals ignored.
/// - `POSIX_SPAWN_SETSIGMASK`, with no signal: the child blocks none,
///   whatever the calling thread blocks.
public enum ChildProcess {
    /// What `run(_:)` returns when the program can't be started or its end
    /// can't be learned: 127, as a shell returns for a command it can't run.
    public static let unrunnableStatus: Int32 = 127

    // A program that a signal ends returns this plus the signal's number,
    // as a shell reports it.
    private static let signalledBase: Int32 = 128

    // A wait status, as sys/wait.h's macros (which Swift can't import)
    // read it: the low 7 bits hold the signal that ended the child, 0 when
    // it exited; the byte above them holds its exit code.
    private static let signalBits: Int32 = 0x7F
    private static let exitCodeShift: Int32 = 8
    private static let exitCodeBits: Int32 = 0xFF

    private static let nullDevice = "/dev/null"

    // Where the child's standard descriptors open `nullDevice`, and how.
    private static let nullOpens: [(descriptor: Int32, access: Int32)] = [
        (STDIN_FILENO, O_RDONLY), (STDOUT_FILENO, O_WRONLY), (STDERR_FILENO, O_WRONLY),
    ]

    private static let spawnFlags =
        POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK

    // Waiting blocks a thread, so it happens here, outside Swift
    // concurrency's pool of threads.
    private static let waitQueue = DispatchQueue(
        label: "org.vinnyt.sashwire.child",
        attributes: .concurrent
    )

    /// Runs `arguments`, an executable's absolute path then its arguments,
    /// waits for it to exit and returns its exit status: its exit code, or
    /// 128 plus the number of the signal that ended it. Returns
    /// `unrunnableStatus` when it can't be started or waited for, and when
    /// `arguments` is empty.
    public static func run(_ arguments: [String]) async -> Int32 {
        await withCheckedContinuation { continuation in
            waitQueue.async {
                continuation.resume(returning: runWaiting(arguments))
            }
        }
    }

    // `run(_:)`, blocking the calling thread, whose signal mask the
    // child doesn't take.
    static func runWaiting(_ arguments: [String]) -> Int32 {
        guard let path = arguments.first else {
            return unrunnableStatus
        }

        do throws(SystemError) {
            return try waitForExit(of: try spawn(path, arguments))
        } catch {
            return unrunnableStatus
        }
    }

    // The exit status a wait status `status` stands for.
    static func exitStatus(decoding status: Int32) -> Int32 {
        let signal = status & signalBits
        guard signal != 0 else {
            return (status >> exitCodeShift) & exitCodeBits
        }

        return signalledBase + signal
    }

    // Starts the program at `path` with `arguments` as its argv, and this
    // process's environment. Returns its process ID.
    private static func spawn(_ path: String, _ arguments: [String]) throws(SystemError) -> pid_t {
        var attributes: posix_spawnattr_t?
        try check(posix_spawnattr_init(&attributes), "posix_spawnattr_init")
        defer { posix_spawnattr_destroy(&attributes) }
        try configure(&attributes)

        var actions: posix_spawn_file_actions_t?
        try check(posix_spawn_file_actions_init(&actions), "posix_spawn_file_actions_init")
        defer { posix_spawn_file_actions_destroy(&actions) }
        for null in nullOpens {
            let opened = posix_spawn_file_actions_addopen(
                &actions,
                null.descriptor,
                nullDevice,
                null.access,
                0
            )
            try check(opened, "posix_spawn_file_actions_addopen")
        }

        // argv: C copies of the arguments, then nil.
        let copies = arguments.map { strdup($0) }
        defer {
            for copy in copies {
                free(copy)
            }
        }
        var child: pid_t = 0
        try check(
            posix_spawn(&child, path, &actions, &attributes, copies + [nil], environ),
            "posix_spawn"
        )
        return child
    }

    // Every signal to its default action, none blocked, and no descriptor
    // but the file actions' passed on.
    private static func configure(_ attributes: inout posix_spawnattr_t?) throws(SystemError) {
        var everySignal = sigset_t()
        sigfillset(&everySignal)
        var noSignal = sigset_t()
        sigemptyset(&noSignal)
        try check(
            posix_spawnattr_setsigdefault(&attributes, &everySignal),
            "posix_spawnattr_setsigdefault"
        )
        try check(posix_spawnattr_setsigmask(&attributes, &noSignal), "posix_spawnattr_setsigmask")
        try check(
            posix_spawnattr_setflags(&attributes, Int16(spawnFlags)),
            "posix_spawnattr_setflags"
        )
    }

    // Waits for `child` to exit and returns its exit status.
    private static func waitForExit(of child: pid_t) throws(SystemError) -> Int32 {
        var status: Int32 = 0
        _ = try SystemCall.retrying("waitpid") {
            Int(waitpid(child, &status, 0))
        }
        return exitStatus(decoding: status)
    }

    // posix_spawn and its helpers return an errno rather than set it:
    // throws `call` failing with `code` unless it is 0.
    private static func check(_ code: Int32, _ call: StaticString) throws(SystemError) {
        guard code == 0 else {
            throw SystemCall.failure(call, code: code)
        }
    }
}
