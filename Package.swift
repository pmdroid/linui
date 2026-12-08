// swift-tools-version: 6.0

import PackageDescription

// Library modules build on any Swift 6 host. The SwiftUI layer is compiled only
// when the manifest is read on a Mac, where the Apple SDKs exist, so `swift test`
// stays headless on Linux. LinearGraphQL (Apollo-generated models and
// LinearClient) is Apple-only too: apollo-ios does not build on Linux (see
// README, GraphQL client). `.macOS(.v14)` and `.iOS(.v17)` are the app's
// deployment targets; they do not stop Linux hosts from building the
// Foundation-only libraries.
//
// The macOS apps are the `LinUI` and `LinUIAgents` executables below. The iOS app is the Xcode
// project generated from `iOS/project.yml`: it compiles the same
// `Sources/LinUI` entry point and links `LinUIFeatures` from this package.

var products: [Product] = [
    .library(name: "LinUICore", targets: ["LinUICore"]),
    .library(name: "LinearAPI", targets: ["LinearAPI"]),
    .library(name: "GitHubAPI", targets: ["GitHubAPI"]),
    .library(name: "LinUIAgent", targets: ["LinUIAgent"]),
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
    .target(
        name: "GitHubAPI",
        dependencies: ["LinearAPI", "LinUICore", .product(name: "Crypto", package: "swift-crypto")]
    ),
    // LinUIAgent runs AI agents for review suggestions: the AgentBackend
    // protocol and the Agent Client Protocol (ACP) client for Codex. Suggestions
    // reference GitHubAPI's parsed diff. Foundation-only, so Linux tests cover
    // it; spawning the agent process works on macOS and Linux.
    .target(name: "LinUIAgent", dependencies: ["LinUICore", "GitHubAPI"]),
    .testTarget(name: "LinUICoreTests", dependencies: ["LinUICore"]),
    .testTarget(
        name: "LinUIAgentTests",
        dependencies: ["LinUIAgent", "LinUICore", "LinearAPI", "GitHubAPI"],
        exclude: ["Fixtures"]
    ),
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
        .executable(name: "LinUIAgents", targets: ["LinUIAgents"]),
    ]
    targets += [
        .target(name: "LinUIFeatures", dependencies: ["LinUICore", "LinearAPI", "GitHubAPI", "LinUIAgent"]),
        // ScreenCaptureKit backs Settings › Experimental › Live windows (off by
        // default). Only the app target uses it; LinUICore holds the settings
        // and app matching, so their tests need no display or permission.
        .target(name: "LinUIWindowSupport", dependencies: ["LinUIFeatures", "LinUICore"]),
        .executableTarget(
            name: "LinUI",
            dependencies: ["LinUIFeatures", "LinUICore", "LinearAPI", "GitHubAPI", "LinUIWindowSupport"],
            linkerSettings: [.linkedFramework("ScreenCaptureKit", .when(platforms: [.macOS]))]
        ),
        .executableTarget(
            name: "LinUIAgents",
            dependencies: ["LinUIFeatures", "LinUICore", "LinearAPI", "LinUIWindowSupport"]
        ),
        .testTarget(
            name: "LinUIFeaturesTests",
            dependencies: ["LinUIFeatures", "LinUICore", "GitHubAPI", "LinUIAgent"]
        ),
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
        .iOS(.v17),
    ],
    products: products,
    dependencies: [
        .package(url: "https://github.com/apple/swift-crypto.git", from: "5.2.0"),
    ] + platformDependencies,
    targets: targets,
    swiftLanguageModes: [.v6]
)
