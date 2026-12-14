// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "GPT-controller",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "SenseControl", targets: ["SenseControl"])],
    targets: [
        .target(name: "ControllerCore"),
        .executableTarget(
            name: "SenseControl", dependencies: ["ControllerCore"],
            resources: [
                .copy("ChatGPT.json"), .copy("GoogleMeet.json"), .copy("VoiceInput.json"), .copy("AppleMusic.json"),
                .copy("Controller3D"), .copy("MXMaster4.png"),
            ]),
        .testTarget(name: "SenseControlTests", dependencies: ["SenseControl", "ControllerCore"]),
    ]
)
