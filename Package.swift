// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "FileRouter",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "filerouter", targets: ["filerouter"]),
    ],
    targets: [
        // Pure logic: no AppKit, no disk, no system calls.
        .target(name: "FileRouterCore"),
        // Thin wrappers around macOS (LaunchServices prefs, lsd, snapshots on disk).
        .target(name: "FileRouterPlatform", dependencies: ["FileRouterCore"]),
        .executableTarget(name: "filerouter", dependencies: ["FileRouterCore", "FileRouterPlatform"]),
        // Bundled as "FileRouter Helper.app" by scripts/bundle.sh.
        .executableTarget(name: "FileRouterHelper", dependencies: ["FileRouterCore", "FileRouterPlatform"]),
        // Bundled as "FileRouter.app" (the window) by scripts/bundle.sh.
        .executableTarget(name: "FileRouterApp", dependencies: ["FileRouterCore", "FileRouterPlatform"]),
        .testTarget(name: "FileRouterCoreTests", dependencies: ["FileRouterCore"]),
        // Runs only inside a temporary folder with stubbed system hooks. Never touches real settings.
        .testTarget(name: "FileRouterPlatformTests", dependencies: ["FileRouterCore", "FileRouterPlatform"]),
    ]
)
