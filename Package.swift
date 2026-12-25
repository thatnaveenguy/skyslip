// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Daily",
    platforms: [.macOS(.v14)],
    dependencies: [
        // Updates: checks the appcast on GitHub Releases once a day.
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1"),
    ],
    targets: [
        // Everything that isn't UI: the feed, when to pop, preferences, colours. Unit tested.
        .target(name: "DailyCore"),
        // The app: the notch panel, the menu bar item and their SwiftUI views.
        .executableTarget(
            name: "Daily",
            dependencies: ["DailyCore", .product(name: "Sparkle", package: "Sparkle")]
        ),
        .testTarget(
            name: "DailyCoreTests",
            dependencies: ["DailyCore"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
