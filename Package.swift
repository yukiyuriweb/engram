// swift-tools-version:6.4
import PackageDescription

let package = Package(
    name: "Engram",
    platforms: [.macOS(.v27)],
    targets: [
        .executableTarget(name: "Engram", path: "Sources/Engram"),
        .testTarget(name: "EngramTests", dependencies: ["Engram"], path: "Tests/EngramTests"),
    ],
    swiftLanguageModes: [.v5]
)
