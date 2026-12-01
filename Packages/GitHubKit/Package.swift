// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "GitHubKit",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "GitHubKit", targets: ["GitHubKit"]),
    ],
    targets: [
        .target(name: "GitHubKit"),
        .testTarget(
            name: "GitHubKitTests",
            dependencies: ["GitHubKit"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
