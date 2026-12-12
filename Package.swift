// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "MacFreeUp",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "MacFreeUp",
            path: "Sources/MacFreeUp"
        ),
        .testTarget(
            name: "MacFreeUpTests",
            dependencies: ["MacFreeUp"],
            path: "Tests/MacFreeUpTests"
        ),
    ]
)
