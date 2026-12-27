// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Sift",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "SiftCore"),
        .executableTarget(name: "Sift", dependencies: ["SiftCore"]),
        .executableTarget(name: "SiftChecks", dependencies: ["SiftCore"]),
    ]
)
