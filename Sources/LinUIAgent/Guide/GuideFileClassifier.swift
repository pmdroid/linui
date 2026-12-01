import Foundation

/// What LinUI can tell about a changed file from its path alone, before the
/// agent sees it.
public enum GuideFileClass: String, Equatable, Sendable {
    /// Lockfiles, snapshots, recorded fixtures, generated code, vendored
    /// code. Must go in a `generated` section.
    case lowSignal
    /// Test code. Must go in a `tests` section.
    case test
    /// Build, CI, package and tool settings. A hint only: the agent may put
    /// these elsewhere.
    case config
    /// Anything else: the agent decides.
    case unclassified

    /// The section kind the file must go in, if LinUI insists on one.
    public var requiredKind: GuideSectionKind? {
        switch self {
        case .lowSignal: .generated
        case .test: .tests
        case .config, .unclassified: nil
        }
    }

    /// The kind LinUI suggests, required or not.
    public var suggestedKind: GuideSectionKind? {
        switch self {
        case .lowSignal: .generated
        case .test: .tests
        case .config: .config
        case .unclassified: nil
        }
    }
}

/// Classifies changed files by path. Rules are conservative: a file only
/// gets `lowSignal` or `test` when its path leaves little doubt, because the
/// validator rejects Guides that put such files elsewhere.
///
/// Order matters: a recorded fixture under `Tests/` is low-signal, not a
/// test.
public enum GuideFileClassifier {
    public static func classify(_ path: String) -> GuideFileClass {
        let components = path.split(separator: "/").map(String.init)
        guard let name = components.last else {
            return .unclassified
        }
        let directories = Set(components.dropLast())
        let lowerName = name.lowercased()
        if isLowSignal(name: name, lowerName: lowerName, directories: directories) {
            return .lowSignal
        }
        if isTest(name: name, directories: directories) {
            return .test
        }
        if isConfig(name: name, lowerName: lowerName, directories: directories) {
            return .config
        }
        return .unclassified
    }

    // MARK: Low-signal

    static let lockfiles: Set<String> = [
        "package.resolved", "package-lock.json", "npm-shrinkwrap.json", "yarn.lock", "pnpm-lock.yaml",
        "bun.lock", "bun.lockb", "cargo.lock", "gemfile.lock", "podfile.lock", "poetry.lock",
        "pipfile.lock", "uv.lock", "composer.lock", "go.sum", "mix.lock", "pubspec.lock", "flake.lock",
        "gradle.lockfile", "packages.lock.json", "cartfile.resolved", "deno.lock", "manifest.lock",
    ]

    static let generatedDirectories: Set<String> = [
        "Generated", "generated", "__generated__", "node_modules", "vendor", "Vendor", "third_party",
        "Pods", "Carthage", "__snapshots__", "__Snapshots__",
    ]

    static let fixtureDirectories: Set<String> = [
        "Fixtures", "fixtures", "__fixtures__", "testdata", "Recordings", "recordings", "cassettes",
    ]

    static let dataExtensions: Set<String> = [
        "json", "xml", "yaml", "yml", "txt", "csv", "html", "har", "bin", "dat", "graphql",
    ]

    static let generatedSuffixes = [
        ".generated.swift", ".generated.ts", ".generated.js", ".g.dart", ".pb.go", ".pb.swift",
        "_pb2.py", "_pb2.pyi", ".min.js", ".min.css", ".designer.cs", ".snap", ".snapshot",
        ".lock", ".lockb", ".js.map", ".css.map",
    ]

    private static func isLowSignal(name: String, lowerName: String, directories: Set<String>) -> Bool {
        if lockfiles.contains(lowerName) || name == "project.pbxproj" {
            return true
        }
        if !directories.isDisjoint(with: generatedDirectories) {
            return true
        }
        if generatedSuffixes.contains(where: lowerName.hasSuffix) {
            return true
        }
        if lowerName.hasPrefix("generatedmocks") || lowerName.hasPrefix("mocks.generated") {
            return true
        }
        let isData = dataExtensions.contains(fileExtension(lowerName))
        return isData && !directories.isDisjoint(with: fixtureDirectories)
    }

    // MARK: Tests

    static let testDirectories: Set<String> = [
        "Tests", "tests", "test", "Test", "__tests__", "spec", "specs", "androidTest", "UITests",
    ]

    /// Matched case-sensitively, so `Contest.swift` isn't a test.
    static let testSuffixes = [
        "Tests.swift", "Test.swift", "Spec.swift", "Tests.kt", "Test.kt", "Test.java", "Tests.cs", "Test.cs",
        "_test.go", "_test.py", "_spec.rb", "_test.rb", "_test.exs",
    ]

    static let testInfixes = [".test.", ".spec.", ".e2e."]

    private static func isTest(name: String, directories: Set<String>) -> Bool {
        if !directories.isDisjoint(with: testDirectories) {
            return true
        }
        if testSuffixes.contains(where: name.hasSuffix) || testInfixes.contains(where: name.contains) {
            return true
        }
        return name.hasPrefix("test_") && name.hasSuffix(".py")
    }

    // MARK: Config

    static let configNames: Set<String> = [
        "package.swift", "package.json", "tsconfig.json", "jsconfig.json", "dockerfile", "makefile",
        "gemfile", "podfile", "cartfile", "cargo.toml", "pyproject.toml", "setup.cfg", "setup.py",
        "go.mod", "build.gradle", "build.gradle.kts", "settings.gradle", "pom.xml", "project.yml",
        "codeowners", "info.plist", "docker-compose.yml", "docker-compose.yaml", "procfile",
    ]

    static let configExtensions: Set<String> = [
        "toml", "ini", "cfg", "conf", "xcconfig", "entitlements", "plist", "yml", "yaml", "xcscheme",
    ]

    static let configDirectories: Set<String> = [
        ".github",
        ".circleci",
        ".gitlab",
        ".buildkite",
        ".devcontainer",
    ]

    private static func isConfig(name: String, lowerName: String, directories: Set<String>) -> Bool {
        if configNames.contains(lowerName) || name.hasPrefix(".") {
            return true
        }
        if !directories.isDisjoint(with: configDirectories) {
            return true
        }
        return configExtensions.contains(fileExtension(lowerName))
    }

    private static func fileExtension(_ lowerName: String) -> String {
        guard let dot = lowerName.lastIndex(of: "."), dot != lowerName.startIndex else {
            return ""
        }
        return String(lowerName[lowerName.index(after: dot)...])
    }
}
