// swift-tools-version:5.9
import PackageDescription

// ScreenHubCore is platform independent, so it can be built and tested on Linux too.
var targets: [Target] = [
    .target(name: "ScreenHubCore"),
    .testTarget(name: "ScreenHubCoreTests", dependencies: ["ScreenHubCore"]),
]

#if os(macOS)
targets += [
    .target(name: "CVirtualDisplay", linkerSettings: [.linkedFramework("CoreGraphics")]),
    .executableTarget(name: "ScreenHub", dependencies: ["ScreenHubCore", "CVirtualDisplay"]),
    .testTarget(name: "ScreenHubTests", dependencies: ["ScreenHub", "CVirtualDisplay"]),
]
#endif

let package = Package(name: "ScreenHub", platforms: [.macOS(.v14)], targets: targets)
