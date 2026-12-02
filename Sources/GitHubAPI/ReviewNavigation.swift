public enum ReviewNavigation {
    public static func step(from index: Int?, count: Int, forward: Bool) -> Int? {
        guard count > 0 else { return nil }
        guard let index, (0 ..< count).contains(index) else { return forward ? 0 : count - 1 }
        return forward ? (index + 1) % count : (index + count - 1) % count
    }
}
