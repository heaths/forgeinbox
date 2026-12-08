// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "GitLabKit",
    defaultLocalization: "en",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "GitLabKit", targets: ["GitLabKit"]),
    ],
    targets: [
        // Localizable.xcstrings holds user-facing error messages; Xcode adds new strings on build.
        .target(name: "GitLabKit", resources: [.process("Resources")]),
        .testTarget(
            name: "GitLabKitTests",
            dependencies: ["GitLabKit"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
