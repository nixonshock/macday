// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "MacDay",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "MacDay",
            path: "Sources/MacDay"
        ),
        // The capture parser is a pure function, so its corpus runs here rather
        // than in the app: ~40 phrasings, no EventKit, no UI.
        .testTarget(
            name: "MacDayTests",
            dependencies: ["MacDay"],
            path: "Tests/MacDayTests"
        )
    ]
)
