// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "SenseGlow",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "SenseGlow", targets: ["SenseGlow"])],
    targets: [
        .target(name: "GlowCore"),
        .executableTarget(name: "SenseGlow", dependencies: ["GlowCore"]),
        .testTarget(name: "GlowCoreTests", dependencies: ["GlowCore"]),
        .testTarget(name: "SyncTests", dependencies: ["SenseGlow", "GlowCore"])
    ]
)
