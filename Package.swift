// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "MacDay",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "MacDay",
            path: "Sources/MacDay"
        )
    ]
)
