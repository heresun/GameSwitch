// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "GameSwitch",
    platforms: [
        .macOS(.v14)
    ],
    targets: [
        .executableTarget(
            name: "GameSwitch",
            path: "Sources/GameSwitch"
        )
    ]
)
