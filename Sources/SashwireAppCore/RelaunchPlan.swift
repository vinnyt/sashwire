// The command that opens Sashwire.app again once this copy has exited.
//
// A second Sashwire can't start while this one holds the socket, so a
// shell waits for this process to go first. The process ID and bundle path
// are the script's positional arguments ($1, $2), never part of its text,
// so no path can change what the shell runs.
enum RelaunchPlan {
    // The shell checks for this process every `checkPause` seconds, at most
    // `checkLimit` times (30 s), then gives up without opening anything.
    private static let checkLimit = 300
    private static let checkPause = "0.1"

    private static let shell = "/bin/sh"
    private static let scriptFlag = "-c"
    private static let bundleSuffix = ".app"
    private static let rootPrefix = "/"

    // Waits for process $1 to exit, then replaces itself with
    // `open -g $2`: in the background, as the CLI opens it, so the new copy
    // doesn't activate with no window to take the keys.
    static let waitScript = #"""
        i=0; while kill -0 "$1" 2>/dev/null; do i=$((i + 1)); \#
        if [ "$i" -ge \#(checkLimit) ]; then exit 1; fi; \#
        /bin/sleep \#(checkPause); done; exec /usr/bin/open -g "$2"
        """#

    // The script's name ($0), as `ps` shows it.
    static let scriptName = "sashwire-reopen"

    // The command to spawn, or nil when Sashwire doesn't run from an app
    // bundle (a debug build), so there's nothing to open. The path must be
    // absolute, so `open` can never read it as an option.
    static func command(processID: Int32, bundlePath: String) -> [String]? {
        guard bundlePath.hasPrefix(rootPrefix), bundlePath.hasSuffix(bundleSuffix) else {
            return nil
        }

        return [shell, scriptFlag, waitScript, scriptName, String(processID), bundlePath]
    }
}
