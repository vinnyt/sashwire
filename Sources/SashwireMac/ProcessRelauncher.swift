import AppKit
import Foundation
import SashwireAppCore
import SashwireCore
import os

/// Starts the command that opens Sashwire.app again, and quits it.
@MainActor
public struct ProcessRelauncher: AppRelaunching {
    private static let category = "setup"

    // Thrown when there is no executable to start. Not private, so its
    // logged domain reads `SashwireMac.ProcessRelauncher.SpawnError`.
    enum SpawnError: Error {
        case emptyCommand
    }

    private let logger = Logger(subsystem: CodeRequirements.appIdentifier, category: category)

    /// A relauncher of this copy of Sashwire.app.
    public init() {}

    /// Starts `command` with its input and output on `/dev/null`, and
    /// doesn't wait for it. When it can't start, logs the error's domain
    /// and code only (its description can name the bundle path or the
    /// user) and rethrows.
    public func spawn(_ command: [String]) throws {
        do {
            try Self.start(command)
        } catch {
            let domain = (error as NSError).domain
            let code = (error as NSError).code
            logger.error("relaunch failed: \(domain, privacy: .public) \(code, privacy: .public)")
            throw error
        }
    }

    /// Quits Sashwire.app the normal way.
    public func quit() {
        NSApp.terminate(nil)
    }

    // Runs `command`'s first element with the rest as its arguments.
    private static func start(_ command: [String]) throws {
        guard let executable = command.first else {
            throw SpawnError.emptyCommand
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = Array(command.dropFirst())
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
    }
}
