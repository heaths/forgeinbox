// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "GitHubKit",
    defaultLocalization: "en",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "GitHubKit", targets: ["GitHubKit"]),
    ],
    targets: [
        // Localizable.xcstrings holds user-facing error messages; Xcode adds new strings on build.
        .target(name: "GitHubKit", resources: [.process("Resources")]),
        .testTarget(
            name: "GitHubKitTests",
            dependencies: ["GitHubKit"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
