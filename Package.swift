// swift-tools-version: 6.2
import PackageDescription

// Every target builds in Swift 6 language mode (strict concurrency) and
// treats warnings as errors, so the tree stays warning-free.
let strictSettings: [SwiftSetting] = [
    .treatAllWarnings(as: .error)
]

// Every target is linted and format-checked as part of the build.
// scripts/test_package_plugins.py fails if a target is missing these.
let lintPlugins: [Target.PluginUsage] = [
    .plugin(name: "SwiftLintPlugin"),
    .plugin(name: "FormatLintPlugin"),
]

// The official SwiftLint release used by SwiftLintPlugin. Bump on purpose,
// together with its checksum and the local `swiftlint` (Brewfile).
let swiftLintVersion = "0.65.1"
let swiftLintRelease = "https://github.com/realm/SwiftLint/releases/download/\(swiftLintVersion)"

let package = Package(
    name: "Sashwire",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .executable(name: "sashwire", targets: ["sashwire"]),
        .executable(name: "SashwireApp", targets: ["SashwireApp"]),

        // Gives SashwireMac its own Xcode scheme, where its #Previews
        // render; an executable's scheme can't host them. Nothing ships it.
        .library(name: "SashwireMac", targets: ["SashwireMac"]),
    ],
    dependencies: [
        // Self-updates. The only third-party dependency
        // (docs/superpowers/specs/2026-12-04-menu-and-updates-design.md).
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1")
    ],
    targets: [
        // Pure logic shared by the app and the CLI. No GUI, capture or
        // input APIs.
        .target(
            name: "SashwireCore",
            swiftSettings: strictSettings,
            plugins: lintPlugins
        ),

        // CLI logic, kept in a library so it can be unit-tested.
        .target(
            name: "SashwireCLI",
            dependencies: ["SashwireCore"],
            swiftSettings: strictSettings,
            plugins: lintPlugins
        ),

        // The system-call code, and the pointer code apart from the
        // exceptions the design lists: descriptors, sockets and the typed
        // errors they throw. libbsm reads peers' audit tokens.
        .target(
            name: "SashwirePOSIX",
            dependencies: ["SashwireCore"],
            swiftSettings: strictSettings,
            linkerSettings: [.linkedLibrary("bsm")],
            plugins: lintPlugins
        ),

        // Checks a process's code signature, named by its audit token,
        // against a code requirement. Calls only Security.
        .target(
            name: "SashwireCodeSign",
            dependencies: ["SashwireCore"],
            swiftSettings: strictSettings,
            plugins: lintPlugins
        ),

        // Sashwire.app's decisions: which windows it lists, capture
        // geometry, error mapping, menu text, log events and active shares.
        // A library, so it can be unit-tested; macOS adapters feed it.
        .target(
            name: "SashwireAppCore",
            dependencies: ["SashwireCore"],
            swiftSettings: strictSettings,
            plugins: lintPlugins
        ),

        // Sashwire.app's macOS adapters: ScreenCaptureKit, AppKit, socket,
        // code-signing and log calls translated to SashwireAppCore's seams.
        // No logic.
        .target(
            name: "SashwireMac",
            dependencies: [
                "SashwireAppCore", "SashwirePOSIX", "SashwireCodeSign", "SashwireCore",
                .product(name: "Sparkle", package: "Sparkle"),
            ],
            swiftSettings: strictSettings,
            plugins: lintPlugins
        ),

        // Thin entry point for the `sashwire` command: adapts SashwireCLI's
        // seams to sockets, processes, the clock and the terminal.
        .executableTarget(
            name: "sashwire",
            dependencies: ["SashwireCLI", "SashwirePOSIX", "SashwireCodeSign", "SashwireCore"],
            swiftSettings: strictSettings,
            plugins: lintPlugins
        ),

        // Sashwire.app's executable (scripts/build_app.py bundles it).
        // Wiring only: menu bar item and macOS calls, no logic. Finds
        // Sparkle.framework in Contents/Frameworks, where build_app.py
        // copies it.
        .executableTarget(
            name: "SashwireApp",
            dependencies: ["SashwireMac", "SashwireAppCore", "SashwireCore"],
            swiftSettings: strictSettings,
            linkerSettings: [
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])
            ],
            plugins: lintPlugins
        ),

        .testTarget(
            name: "SashwireCoreTests",
            dependencies: ["SashwireCore"],
            resources: [.copy("Fixtures")],
            swiftSettings: strictSettings,
            plugins: lintPlugins
        ),
        .testTarget(
            name: "SashwireCLITests",
            dependencies: ["SashwireCLI", "SashwireCore", "SashwireTestSupport"],
            swiftSettings: strictSettings,
            plugins: lintPlugins
        ),
        .testTarget(
            name: "SashwirePOSIXTests",
            dependencies: ["SashwirePOSIX", "SashwireCore"],
            swiftSettings: strictSettings,
            plugins: lintPlugins
        ),
        .testTarget(
            name: "SashwireCodeSignTests",
            dependencies: [
                "SashwireCodeSign", "SashwirePOSIX", "SashwireCore", "SashwireTestSupport",
            ],
            swiftSettings: strictSettings,
            plugins: lintPlugins
        ),
        .testTarget(
            name: "SashwireAppCoreTests",
            dependencies: ["SashwireAppCore", "SashwireCore", "SashwireTestSupport"],
            swiftSettings: strictSettings,
            plugins: lintPlugins
        ),

        // The CLI and an app session talking over a real socket pair, with
        // fakes only at the edges (capture, catalog, verifier, terminal).
        // SashwireMac gives the app end its production adapter.
        .testTarget(
            name: "SashwireEndToEndTests",
            dependencies: [
                "SashwireCLI", "SashwireAppCore", "SashwireMac", "SashwirePOSIX", "SashwireCore",
                "SashwireTestSupport",
            ],
            swiftSettings: strictSettings,
            plugins: lintPlugins
        ),

        // Scripted fakes of the seams, shared by the test targets. Tests
        // only: no product depends on it.
        .target(
            name: "SashwireTestSupport",
            dependencies: ["SashwireAppCore", "SashwireCLI", "SashwireCore", "SashwirePOSIX"],
            path: "Tests/SashwireTestSupport",
            swiftSettings: strictSettings,
            plugins: lintPlugins
        ),

        // Runs the toolchain's swift-format in lint mode on each target.
        .plugin(
            name: "FormatLintPlugin",
            capability: .buildTool()
        ),

        // Runs SwiftLint on each target. Passes no environment to the tool.
        .plugin(
            name: "SwiftLintPlugin",
            capability: .buildTool(),
            dependencies: ["SwiftLintBinary"]
        ),

        // SwiftLint, pinned by checksum (see swiftLintVersion above).
        .binaryTarget(
            name: "SwiftLintBinary",
            url: "\(swiftLintRelease)/SwiftLintBinary.artifactbundle.zip",
            checksum: "c3a1d77647ca18c1b7e9be7dbc6cd4490d26422f28814b76370244ff61970869"
        ),
    ],
    swiftLanguageModes: [.v6]
)
