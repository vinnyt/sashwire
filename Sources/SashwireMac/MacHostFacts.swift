import Foundation
import SashwireAppCore
import SystemConfiguration

/// This Mac and this copy of Sashwire.app, as macOS reports them.
public enum MacHostFacts {
    /// The facts now: the user's short name, the Mac's local host name,
    /// the home folder, the app bundle's path, this process's ID and the
    /// form this macOS gives the permission to control apps.
    public static func read() -> HostFacts {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return HostFacts(
            userName: NSUserName(),
            localHostName: SCDynamicStoreCopyLocalHostName(nil) as String?,
            homeDirectory: NSHomeDirectory(),
            bundlePath: Bundle.main.bundlePath,
            processID: ProcessInfo.processInfo.processIdentifier,
            controlPermission: ControlPermission(
                major: version.majorVersion, minor: version.minorVersion))
    }
}
