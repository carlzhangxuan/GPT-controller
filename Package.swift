// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "GPT-controller",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "SenseControl", targets: ["SenseControl"])],
    targets: [
        .executableTarget(name: "SenseControl"),
        .testTarget(name: "SenseControlTests", dependencies: ["SenseControl"]),
    ]
)
