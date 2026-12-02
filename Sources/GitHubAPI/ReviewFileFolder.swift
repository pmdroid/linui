public struct ReviewFileFolder: Identifiable, Sendable {
    public let path: String
    public let files: [PullRequestFileDiff]

    public var id: String {
        path
    }

    public static func group(_ files: [PullRequestFileDiff]) -> [Self] {
        var order: [String] = []
        var groups: [String: [PullRequestFileDiff]] = [:]
        for file in files {
            let path = file.id.lastIndex(of: "/").map { String(file.id[..<$0]) } ?? ""
            if groups[path] == nil {
                order.append(path)
            }
            groups[path, default: []].append(file)
        }
        return order.map { Self(path: $0, files: groups[$0] ?? []) }
    }
}
