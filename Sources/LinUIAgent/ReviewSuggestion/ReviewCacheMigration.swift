import Foundation

public enum ReviewCacheMigration {
    public static func run(defaults: UserDefaults, cacheDirectory: URL?) {
        defaults.removeObject(forKey: "review.tab")
        defaults.removeObject(forKey: "review.diffGrouping")
        guard let cacheDirectory else { return }
        let obsolete = cacheDirectory.appendingPathComponent("Guides", isDirectory: true)
        try? FileManager.default.removeItem(at: obsolete)
    }
}
