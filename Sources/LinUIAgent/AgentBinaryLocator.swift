import Foundation

/// Where an agent binary was looked for and whether it was found: the
/// status line and setup hint in Settings › Agent.
public struct BinaryLookup: Equatable, Sendable {
    public enum Status: Equatable, Sendable {
        /// The absolute path of an executable file.
        case found(String)
        case notFound
        /// A file at this path exists but can't be run.
        case notExecutable(String)
    }

    /// The configured command: a bare name looked up in `searched`, or a path.
    public var command: String
    public var status: Status
    /// The directories searched for a bare name, in order. Empty for a path.
    public var searched: [String]
    /// How to install the binary, when the backend has a known installer.
    public var installHint: String?

    public init(command: String, status: Status, searched: [String] = [], installHint: String? = nil) {
        self.command = command
        self.status = status
        self.searched = searched
        self.installHint = installHint
    }

    public var path: String? {
        guard case let .found(path) = status else {
            return nil
        }
        return path
    }

    /// What's wrong, with how to fix it. Nil when the binary was found.
    public var problem: String? {
        switch status {
        case .found:
            return nil
        case let .notExecutable(path):
            return "\(path) isn't an executable file. Choose the agent binary itself, "
                + "or leave the path empty to look for \(command) in the usual places."
        case .notFound:
            var text = command.contains("/")
                ? "There is no agent at \(command)."
                : "LinUI couldn't find \(command) in \(searched.isEmpty ? "PATH" : "PATH or the usual install folders")."
            if let installHint {
                text += " \(installHint)"
            }
            return text + " Everything else in LinUI works without it."
        }
    }
}

/// Finds an agent binary. Apps launched from the Dock or at login don't get
/// the shell's `PATH`, so besides `PATH` this looks in the folders Homebrew,
/// npm, Bun, Volta, mise and nvm install into.
public struct AgentBinaryLocator: Sendable {
    public var searchDirectories: [String]
    public var homeDirectory: String
    private let isExecutable: @Sendable (String) -> Bool
    private let exists: @Sendable (String) -> Bool

    public init(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: String = NSHomeDirectory(),
        isExecutable: @escaping @Sendable (String) -> Bool = AgentBinaryLocator.isExecutableFile,
        exists: @escaping @Sendable (String) -> Bool = AgentBinaryLocator.isFile
    ) {
        self.homeDirectory = homeDirectory
        self.isExecutable = isExecutable
        self.exists = exists
        searchDirectories = Self.searchDirectories(environment: environment, home: homeDirectory)
    }

    /// A regular file with the execute bit (directories have it too).
    public static func isExecutableFile(_ path: String) -> Bool {
        isFile(path) && FileManager.default.isExecutableFile(atPath: path)
    }

    public static func isFile(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && !isDirectory
            .boolValue
    }

    /// Looks up `command`. A command with a `/` (or starting with `~`) is a
    /// path; anything else is a name searched in `searchDirectories`.
    public func locate(_ command: String, installHint: String? = nil) -> BinaryLookup {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("~") || trimmed.contains("/") {
            let path = expandingTilde(trimmed)
            let status: BinaryLookup.Status = if isExecutable(path) {
                .found(path)
            } else if exists(path) {
                .notExecutable(path)
            } else {
                .notFound
            }
            return BinaryLookup(command: trimmed, status: status, installHint: installHint)
        }
        for directory in searchDirectories {
            let candidate = (directory as NSString).appendingPathComponent(trimmed)
            if isExecutable(candidate) {
                return BinaryLookup(
                    command: trimmed,
                    status: .found(candidate),
                    searched: searchDirectories,
                    installHint: installHint
                )
            }
        }
        return BinaryLookup(
            command: trimmed,
            status: .notFound,
            searched: searchDirectories,
            installHint: installHint
        )
    }

    /// `PATH` for the agent process: the binary's own folder first (an npm
    /// install's `#!/usr/bin/env node` needs `node` next to it), then the
    /// searched folders.
    public func childPath(forBinaryAt path: String) -> String {
        var directories = [(path as NSString).deletingLastPathComponent]
        for directory in searchDirectories where !directories.contains(directory) {
            directories.append(directory)
        }
        return directories.joined(separator: ":")
    }

    private func expandingTilde(_ path: String) -> String {
        guard path == "~" || path.hasPrefix("~/") else {
            return path
        }
        return homeDirectory + path.dropFirst()
    }

    private static func searchDirectories(environment: [String: String], home: String) -> [String] {
        var directories: [String] = []
        func add(_ directory: String) {
            guard !directory.isEmpty, !directories.contains(directory) else {
                return
            }
            directories.append(directory)
        }
        for entry in (environment["PATH"] ?? "").split(separator: ":") {
            add(String(entry))
        }
        for directory in ["/opt/homebrew/bin", "/usr/local/bin"] {
            add(directory)
        }
        for relative in [
            ".local/bin",
            ".npm-global/bin",
            ".bun/bin",
            ".volta/bin",
            ".local/share/mise/shims",
        ] {
            add((home as NSString).appendingPathComponent(relative))
        }
        for directory in nvmBinDirectories(home: home) {
            add(directory)
        }
        for directory in ["/usr/bin", "/bin"] {
            add(directory)
        }
        return directories
    }

    /// `~/.nvm/versions/node/<version>/bin`, newest version name first.
    private static func nvmBinDirectories(home: String) -> [String] {
        let versions = (home as NSString).appendingPathComponent(".nvm/versions/node")
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: versions) else {
            return []
        }
        return names.sorted { $0.compare($1, options: .numeric) == .orderedDescending }
            .map { (versions as NSString).appendingPathComponent("\($0)/bin") }
    }
}
