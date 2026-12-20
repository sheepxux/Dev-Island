// swift-tools-version: 5.10
import Foundation
import PackageDescription

// `#Preview` macros require the PreviewsMacros plugin shipped with the full
// Xcode app. When only Command Line Tools are present, gate previews behind
// the PREVIEWS flag so `swift build` still succeeds. Xcode builds get them
// automatically.
let hasXcode = FileManager.default.fileExists(atPath: "/Applications/Xcode.app")

// C side: previews under Xcode, suppress preview-related warnings in debug.
let appSettings: [SwiftSetting] = {
    var s: [SwiftSetting] = [
        .unsafeFlags(["-suppress-warnings"], .when(configuration: .debug)),
    ]
    if hasXcode { s.append(.define("PREVIEWS")) }
    return s
}()

// S side: IslandCore opts into strict concurrency.
let coreSettings: [SwiftSetting] = [
    .enableExperimentalFeature("StrictConcurrency"),
]

let package = Package(
    name: "Island",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "IslandApp",     targets: ["IslandApp"]),
        .library(   name: "IslandAppLib",  targets: ["IslandAppLib"]),
        .library(   name: "IslandCore",    targets: ["IslandCore"]),
        .executable(name: "IslandCoreCLI", targets: ["IslandCoreCLI"]),
        .executable(name: "IslandHookPayload", targets: ["IslandHookPayload"]),
    ],
    dependencies: [
        .package(url: "https://github.com/hummingbird-project/hummingbird.git", from: "2.0.0"),
        .package(url: "https://github.com/stephencelis/SQLite.swift.git",        from: "0.15.0"),
        // Exact pin: Kimi Code stores Hooks in a user-authored TOML file.
        // Dev Island uses this spec-compliant parser only to validate the
        // complete document before and after byte-preserving managed-block
        // edits; parser changes are part of the config-safety boundary.
        .package(url: "https://github.com/mattt/swift-toml.git", exact: "2.0.0"),
        // Exact pin: validates Hermes YAML before byte-preserving Hook edits.
        .package(url: "https://github.com/jpsim/Yams.git", exact: "6.2.2"),
        // Exact pin: Sparkle is part of the app's update trust boundary.
        // Version changes must be reviewed together with the framework-copy,
        // signing, appcast-generation, and security-invariant checks.
        .package(url: "https://github.com/sparkle-project/Sparkle.git", exact: "2.9.6"),
    ],
    targets: [
        // ── C 侧：前端 App ────────────────────────────────────────────
        // Tiny exec shim: @main + AppDelegate. All view code lives in
        // IslandAppLib so SwiftUI Previews work under Xcode 26 (executable
        // targets require ENABLE_DEBUG_DYLIB which SPM does not expose).
        .executableTarget(
            name: "IslandApp",
            dependencies: ["IslandAppLib", "IslandCore"],
            path: "IslandApp",
            // Everything under IslandApp/Resources/ (Info.plist, AppIcon,
            // MenuBarIcon…) follows the conventional bundle layout that
            // build-app.sh copies into Island.app/Contents/. They are NOT
            // swift-side resources (the SPM binary is wrapped by
            // build-app.sh, not shipped as an SPM bundle), so the whole
            // directory is excluded: silences the "unhandled files"
            // warning for current AND future assets, and prevents SPM from
            // copying them into the bare executable's resource path.
            exclude: ["Resources"],
            swiftSettings: appSettings
        ),
        .target(
            name: "IslandAppLib",
            dependencies: [
                "IslandCore",
                .product(name: "Sparkle", package: "Sparkle"),
            ],
            path: "IslandAppLib",
            resources: [
                .process("Resources"),
            ],
            swiftSettings: appSettings
        ),

        // ── S 侧：IslandCore 完整实现 ─────────────────────────────────
        // cloudflared is no longer a bundled resource. CloudflaredProcess
        // resolves the binary at runtime in this order: bundled (kept as
        // an opt-in path for future use, currently absent), Homebrew
        // standard locations (/opt/homebrew/bin, /usr/local/bin), then
        // `$PATH`. The Cask formula declares
        // `depends_on cask: "cloudflared"` so brew users get the binary
        // at install time. If the binary is missing entirely (manual
        // build, offline machine, etc.), TunnelManager catches the
        // launch failure and PollingFallback's 60s loop takes over.
        .target(
            name: "IslandCore",
            dependencies: [
                .product(name: "Hummingbird", package: "hummingbird"),
                .product(name: "SQLite",      package: "SQLite.swift"),
                .product(name: "TOML",        package: "swift-toml"),
                .product(name: "Yams",        package: "Yams"),
            ],
            path: "IslandCore/Sources/IslandCore",
            swiftSettings: coreSettings
        ),

        // ── S 侧：CLI 集成测试工具 ────────────────────────────────────
        .executableTarget(
            name: "IslandCoreCLI",
            dependencies: ["IslandCore"],
            path: "IslandCoreCLI/Sources/IslandCoreCLI"
        ),
        // A small system-library-only stdin filter. It never initializes the
        // app, connects to a service, or loads the connector dependency graph.
        .executableTarget(
            name: "IslandHookPayload",
            path: "IslandHookPayload",
            swiftSettings: coreSettings
        ),

        // ── S 侧：单元测试 ────────────────────────────────────────────
        .testTarget(
            name: "IslandCoreTests",
            dependencies: [
                "IslandCore",
                "IslandHookPayload",
                .product(name: "Hummingbird", package: "hummingbird"),
                .product(name: "SQLite", package: "SQLite.swift"),
            ],
            path: "IslandCoreTests/Sources/IslandCoreTests"
        ),
        .testTarget(
            name: "IslandAppLibTests",
            dependencies: ["IslandAppLib", "IslandCore"],
            path: "IslandAppLibTests/Sources/IslandAppLibTests"
        ),
    ]
)
