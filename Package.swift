// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "TingMo",
    platforms: [.macOS(.v26)],
    targets: [
        .executableTarget(name: "TingMo"),
        .testTarget(name: "TingMoTests", dependencies: ["TingMo"])
    ]
)
