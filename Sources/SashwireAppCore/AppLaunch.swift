/// Sashwire.app's first step: standard input, output and error go to
/// `/dev/null` before anything that can log starts.
///
/// Whatever launched the app chose descriptors 0, 1 and 2. With
/// `OS_ACTIVITY_DT_MODE` set, os_log copies every line the app logs to
/// descriptor 2, and macOS names a socket's peer by the process that last
/// used the socket, even by a write that failed. So a program that left a
/// socket of its own there could have the app's log lines mark it as that
/// socket's user (docs/SECURITY-MODEL.md, CLI and app). The app reads
/// nothing from 0 and needs nothing it writes to 1 or 2.
///
/// Descriptors above 2 are left open: by the time this runs, code that
/// ran before `main` may hold some of them, and closing one would pull it
/// from under its owner.
public enum AppLaunch {
    // Input, output and error, in the order they are pointed at /dev/null.
    private static let standardDescriptors: [Int32] = [0, 1, 2]

    /// Points 0, 1 and 2 at `/dev/null` through `calls`, in that order,
    /// then runs `start`, which starts everything that can log. A call
    /// that fails is thrown, and `start` doesn't run.
    public static func run(descriptors calls: some DescriptorCalls, start: () -> Void) throws {
        try silence(calls)
        start()
    }

    // Opens /dev/null, makes 0, 1 and 2 copies of it, and closes the
    // descriptor it opened, even after a failure. When the launcher left
    // one of the three closed, /dev/null opens as that one and stays open.
    private static func silence(_ calls: some DescriptorCalls) throws {
        let null = try calls.openNull()
        defer {
            if !standardDescriptors.contains(null) {
                calls.close(null)
            }
        }

        for target in standardDescriptors {
            try calls.duplicate(null, onto: target)
        }
    }
}
