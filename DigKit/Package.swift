// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DigKit",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "DigKit", targets: ["DigKit"])
    ],
    targets: [
        .target(
            name: "DigKit",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "DigKitTests",
            dependencies: ["DigKit"],
            resources: [.copy("Fixtures")],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
