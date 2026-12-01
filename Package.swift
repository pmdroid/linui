// swift-tools-version: 6.0

import PackageDescription

// Library modules build on any Swift 6 host. The SwiftUI app is compiled only
// on macOS, where the platform SDK exists, so `swift test` stays headless.
// LinearGraphQL (Apollo-generated models and LinearClient) is macOS-only too:
// apollo-ios does not build on Linux (see README, GraphQL client).
// `.macOS(.v14)` is the app's deployment target; it does not stop Linux hosts
// from building the Foundation-only libraries.

var products: [Product] = [
    .library(name: "LinUICore", targets: ["LinUICore"]),
    .library(name: "LinearAPI", targets: ["LinearAPI"]),
    .library(name: "GitHubAPI", targets: ["GitHubAPI"]),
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
    // GitHubAPI reuses LinearAPI's HTTP transport and Keychain item helpers,
    // and LinUICore's review models.
    .target(name: "GitHubAPI", dependencies: ["LinearAPI", "LinUICore"]),
    .testTarget(name: "LinUICoreTests", dependencies: ["LinUICore"]),
    .testTarget(
        name: "LinearAPITests",
        dependencies: ["LinearAPI", "LinUICore"],
        exclude: ["Fixtures"]
    ),
    .testTarget(
        name: "GitHubAPITests",
        dependencies: ["GitHubAPI", "LinearAPI", "LinUICore"],
        exclude: ["Fixtures"]
    ),
]

var platformDependencies: [Package.Dependency] = []

#if os(macOS)
    // macOS only: apollo-ios ships a command plugin that imports `os`, which SwiftPM compiles
    // during any build that declares the package, so declaring it on Linux breaks `swift test`.
    // Pinned exactly because Scripts/codegen.sh runs apollo-ios-cli of the same version, and
    // generated code must match the runtime it was generated for.
    platformDependencies += [
        .package(url: "https://github.com/apollographql/apollo-ios.git", exact: "2.5.0"),
    ]
    products += [
        .library(name: "LinUIFeatures", targets: ["LinUIFeatures"]),
        .library(name: "LinearGraphQL", targets: ["LinearGraphQL"]),
        .executable(name: "LinUI", targets: ["LinUI"]),
    ]
    targets += [
        .target(name: "LinUIFeatures", dependencies: ["LinUICore", "LinearAPI", "GitHubAPI"]),
        .executableTarget(
            name: "LinUI",
            dependencies: ["LinUIFeatures", "LinUICore", "LinearAPI", "GitHubAPI"]
        ),
        .testTarget(name: "LinUIFeaturesTests", dependencies: ["LinUIFeatures", "LinUICore"]),
        .target(
            name: "LinearGraphQL",
            dependencies: [
                "LinearAPI",
                "LinUICore",
                .product(name: "Apollo", package: "apollo-ios"),
                .product(name: "ApolloAPI", package: "apollo-ios"),
            ]
        ),
        .testTarget(
            name: "LinearGraphQLTests",
            dependencies: [
                "LinearGraphQL",
                "LinearAPI",
                "LinUICore",
                .product(name: "Apollo", package: "apollo-ios"),
                .product(name: "ApolloAPI", package: "apollo-ios"),
            ],
            exclude: ["Fixtures"]
        ),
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
    ] + platformDependencies,
    targets: targets,
    swiftLanguageModes: [.v6]
)
