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
            // The bridge sources Mole's own shell libraries so dig scans and
            // removes exactly what the CLI would, rather than reimplementing it.
            resources: [.copy("Resources/mole-bridge.sh"), .copy("Resources/dig-admin.sh")],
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
