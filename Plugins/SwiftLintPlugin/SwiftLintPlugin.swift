import Foundation
import PackagePlugin

/// Fails the build on any SwiftLint violation (`.swiftlint.yml` sets
/// `strict`). Runs the checksum-pinned SwiftLint release binary.
///
/// No environment is passed to the tool: when a command fails, SwiftPM
/// prints its environment, which would expose the developer's secrets.
@main
struct SwiftLintPlugin: BuildToolPlugin {
    private static let toolName = "swiftlint"
    private static let configurationFile = ".swiftlint.yml"

    func createBuildCommands(context: PluginContext, target: Target) throws -> [Command] {
        guard let sourceTarget = target as? SourceModuleTarget else {
            return []
        }

        let swiftFiles = sourceTarget.sourceFiles(withSuffix: "swift").map(\.url)
        guard !swiftFiles.isEmpty else {
            return []
        }

        let tool = try context.tool(named: Self.toolName)
        let configuration = context.package.directoryURL.appending(path: Self.configurationFile)
        let workDirectory = context.pluginWorkDirectoryURL

        return [
            .prebuildCommand(
                displayName: "SwiftLint \(target.name)",
                executable: tool.url,
                arguments: [
                    "lint", "--quiet", "--strict", "--force-exclude",
                    "--config", configuration.path(),
                    "--cache-path", workDirectory.appending(path: "cache").path(),
                ] + swiftFiles.map { $0.path() },
                outputFilesDirectory: workDirectory.appending(path: "output")
            )
        ]
    }
}
