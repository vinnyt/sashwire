import Foundation
import PackagePlugin

/// Fails the build when a target's Swift files aren't formatted to the
/// repository's `.swift-format` rules. Uses the toolchain's swift-format,
/// so it adds no dependency.
@main
struct FormatLintPlugin: BuildToolPlugin {
    private static let toolName = "swift-format"
    private static let configurationFile = ".swift-format"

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

        return [
            .prebuildCommand(
                displayName: "swift-format lint \(target.name)",
                executable: tool.url,
                arguments: ["lint", "--strict", "--configuration", configuration.path()]
                    + swiftFiles.map { $0.path() },
                outputFilesDirectory: context.pluginWorkDirectoryURL.appending(path: "format-lint")
            )
        ]
    }
}
