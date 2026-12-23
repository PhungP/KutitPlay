/// Folders and files the user keeps out of the library.
public struct HiddenPaths: Sendable {
    private let keys: Set<String>

    public init(_ keys: some Sequence<String>) {
        self.keys = Set(keys)
    }

    public static func key(source: String, path: String) -> String { "\(source)/\(path)" }

    /// True for a hidden entry and for everything inside a hidden folder.
    public func hides(source: String, path: String) -> Bool {
        guard !keys.isEmpty else { return false }
        var key = source
        for part in path.split(separator: "/", omittingEmptySubsequences: false) {
            key += "/" + part
            if keys.contains(key) { return true }
        }
        return false
    }
}
