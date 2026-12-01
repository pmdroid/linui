import Foundation
import LinUICore
import Testing

struct LocalAccountDataTests {
    @Test func purgeRemovesAccountDataAndKeepsPreferences() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("linui-purge-\(UUID().uuidString)", isDirectory: true)
        let caches = root.appendingPathComponent("Caches/com.pmdroid.linui", isDirectory: true)
        let account = root.appendingPathComponent("Support/com.pmdroid.linui/Account", isDirectory: true)
        let missing = root.appendingPathComponent("Never/Created", isDirectory: true)
        for directory in [caches, account] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data("x".utf8).write(to: directory.appendingPathComponent("data.json"))
        }
        let suite = "linui-purge-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        defaults.set("Ada", forKey: "account.viewer")
        defaults.set(Data([1, 2]), forKey: "account.inbox")
        defaults.set(["row-1"], forKey: "notifications.ledger")
        defaults.set(["pr-1"], forKey: "reviews.seenMarks")
        defaults.set(60.0, forKey: PollSettings.activeIntervalKey)
        defaults.set(false, forKey: InboxPreferences.autoMarkReadKey)
        defaults.set("{}", forKey: "notifications.preferences")

        let data = LocalAccountData(directories: [caches, account, missing])
        let leftovers = data.purge(defaults: defaults)

        #expect(leftovers.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: caches.path))
        #expect(!FileManager.default.fileExists(atPath: account.path))
        for key in ["account.viewer", "account.inbox", "notifications.ledger", "reviews.seenMarks"] {
            #expect(defaults.object(forKey: key) == nil, "\(key) should be purged")
        }
        #expect(defaults.double(forKey: PollSettings.activeIntervalKey) == 60)
        #expect(defaults.object(forKey: InboxPreferences.autoMarkReadKey) as? Bool == false)
        #expect(defaults.string(forKey: "notifications.preferences") == "{}")
    }

    @Test func purgeKeepsAStoreThatIsStillOpen() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("linui-purge-\(UUID().uuidString)", isDirectory: true)
        let account = root.appendingPathComponent("Account", isDirectory: true)
        let store = account.appendingPathComponent("WorkspaceCache", isDirectory: true)
        try FileManager.default.createDirectory(at: store, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: account.appendingPathComponent("data.json"))
        try Data("db".utf8).write(to: store.appendingPathComponent("workspace.store"))
        let suite = "linui-purge-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let data = LocalAccountData(directories: [account])

        // An open store holds its lock: its files stay, everything else goes.
        do {
            let lock =
                try #require(try StoreFileLock(url: store.appendingPathComponent("workspace.store.lock")))
            withExtendedLifetime(lock) {
                #expect(data.purge(defaults: defaults) == [account])
            }
        }
        #expect(FileManager.default.fileExists(atPath: store.appendingPathComponent("workspace.store").path))
        #expect(!FileManager.default.fileExists(atPath: account.appendingPathComponent("data.json").path))

        // Closed, it is deleted like the rest.
        #expect(data.purge(defaults: defaults).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: account.path))
    }

    @Test func accountKeysFollowThePrefixAndTheList() {
        let data = LocalAccountData(directories: [])
        #expect(data.isAccountKey("account.viewer"))
        #expect(data.isAccountKey("notifications.ledger"))
        #expect(!data.isAccountKey("accounts"))
        #expect(!data.isAccountKey(PollSettings.inactiveIntervalKey))
        #expect(!data.isAccountKey(InboxPreferences.autoMarkReadKey))
    }

    @Test func standardLocationsAreScopedToTheBundle() throws {
        let data = LocalAccountData.standard(bundleIdentifier: "com.example.test")
        #expect(data.directories.count == 2)
        #expect(data.directories.allSatisfy { $0.path.contains("com.example.test") })
        let account = try #require(data.directories.last)
        #expect(account.lastPathComponent == "Account")
    }

    @Test func workspaceURLNeedsAPlainSlug() {
        var account = LinearAccount.sample
        #expect(account.workspaceURL == URL(string: "https://linear.app/northwind"))
        account.workspaceURLKey = "../evil"
        #expect(account.workspaceURL == nil)
        account.workspaceURLKey = ""
        #expect(account.workspaceURL == nil)
    }
}
