// swift-tools-version: 6.0

import PackageDescription

// Library modules build on any Swift 6 host. The SwiftUI app is compiled only
// on macOS, where the platform SDK exists, so `swift test` stays headless.
// `.macOS(.v14)` is the app's deployment target; it does not stop Linux hosts
// from building the Foundation-only libraries.

var products: [Product] = [
    .library(name: "LinUICore", targets: ["LinUICore"]),
    .library(name: "LinearAPI", targets: ["LinearAPI"]),
    .library(name: "GitHubAPI", targets: ["GitHubAPI"]),
    .library(name: "PushRelay", targets: ["PushRelay"]),
]

var targets: [Target] = [
    .target(name: "LinUICore"),
    .target(
        name: "LinearAPI",
        dependencies: [
            "LinUICore",
            .product(name: "Crypto", package: "swift-crypto"),
        ]
    ),
    .target(name: "GitHubAPI"),
    // Client for the optional push relay in relay/. Nothing else depends on it.
    .target(name: "PushRelay", dependencies: ["LinearAPI"]),
    .testTarget(name: "LinUICoreTests", dependencies: ["LinUICore"]),
    .testTarget(
        name: "LinearAPITests",
        dependencies: ["LinearAPI", "LinUICore"],
        exclude: ["Fixtures"]
    ),
    .testTarget(name: "PushRelayTests", dependencies: ["PushRelay", "LinearAPI"]),
    .testTarget(
        name: "GitHubAPITests",
        dependencies: ["GitHubAPI"],
        exclude: ["Fixtures"]
    ),
]

#if os(macOS)
    products += [
        .library(name: "LinUIFeatures", targets: ["LinUIFeatures"]),
        .executable(name: "LinUI", targets: ["LinUI"]),
    ]
    targets += [
        .target(name: "LinUIFeatures", dependencies: ["LinUICore"]),
        .executableTarget(name: "LinUI", dependencies: ["LinUIFeatures"]),
    ]
#endif

let package = Package(
    name: "LinUI",
    platforms: [
        .macOS(.v14),
    ],
    products: products,
    dependencies: [
        .package(url: "https://github.com/apple/swift-crypto.git", from: "5.2.0"),
    ],
    targets: targets,
    swiftLanguageModes: [.v6]
)
