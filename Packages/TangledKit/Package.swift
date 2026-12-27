// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "TangledKit",
    defaultLocalization: "en",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "TangledKit", targets: ["TangledKit"]),
    ],
    targets: [
        // Localizable.xcstrings holds user-facing error messages; Xcode adds new strings on build.
        .target(name: "TangledKit", resources: [.process("Resources")]),
        .testTarget(
            name: "TangledKitTests",
            dependencies: ["TangledKit"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
