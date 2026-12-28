// swift-tools-version:6.0
import PackageDescription

var targets: [Target] = [
    .target(name: "HypatiaCore"),
    .testTarget(name: "HypatiaCoreTests", dependencies: ["HypatiaCore"]),
]
#if os(macOS)
targets.append(.executableTarget(name: "Hypatia", dependencies: ["HypatiaCore"]))
#endif

let package = Package(name: "Hypatia", platforms: [.macOS(.v15)], targets: targets, swiftLanguageModes: [.v5])
