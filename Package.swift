// swift-tools-version:6.0
import PackageDescription

var targets: [Target] = [
    .target(name: "HypathiaCore"),
    .testTarget(name: "HypathiaCoreTests", dependencies: ["HypathiaCore"]),
]
#if os(macOS)
targets.append(.executableTarget(name: "Hypathia", dependencies: ["HypathiaCore"]))
#endif

let package = Package(name: "Hypathia", platforms: [.macOS(.v15)], targets: targets, swiftLanguageModes: [.v5])
