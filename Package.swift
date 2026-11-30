// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "DayPlanner",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "DayPlanner",
            path: "Sources/DayPlanner"
        )
    ]
)
