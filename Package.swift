// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Sift",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "SiftCore"),
        .target(name: "SiftField", dependencies: ["SiftCore"]),
        .executableTarget(name: "Sift", dependencies: ["SiftCore", "SiftField"]),
        .executableTarget(name: "SiftChecks", dependencies: ["SiftCore", "SiftField"]),
    ]
)
