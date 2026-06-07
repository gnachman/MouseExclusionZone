// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MouseExclusionZone",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "MouseExclusionZone",
            path: "Sources/MouseExclusionZone",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
