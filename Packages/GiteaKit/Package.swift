// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "GiteaKit",
    defaultLocalization: "en",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "GiteaKit", targets: ["GiteaKit"]),
    ],
    targets: [
        // Localizable.xcstrings holds user-facing error messages; Xcode adds new strings on build.
        .target(name: "GiteaKit", resources: [.process("Resources")]),
        .testTarget(
            name: "GiteaKitTests",
            dependencies: ["GiteaKit"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
