import Foundation

/// Recently opened comics, newest first. Each keeps a bookmark so a renamed or moved file is still found.
/// Nothing is looked up on disk until a comic is chosen, so showing the menu never triggers a permission prompt.
public struct RecentList: Codable, Equatable, Sendable {
    public struct Item: Codable, Hashable, Sendable {
        public var path: String
        var bookmark: Data?
        public var name: String { (path as NSString).lastPathComponent }
    }
    public private(set) var items: [Item] = []
    public static let limit = 15

    public init() {}

    public mutating func add(_ url: URL) {
        let bookmark = try? url.bookmarkData()
        items.removeAll { $0.path == url.path || ($0.bookmark != nil && $0.bookmark == bookmark) }
        items.insert(Item(path: url.path, bookmark: bookmark), at: 0)
        items = Array(items.prefix(Self.limit))
    }

    public mutating func remove(_ item: Item) { items.removeAll { $0 == item } }

    /// Where the comic is now, or nil if it is gone.
    public static func locate(_ item: Item) -> URL? {
        if FileManager.default.fileExists(atPath: item.path) { return URL(fileURLWithPath: item.path) }
        var stale = false
        guard let b = item.bookmark, let url = try? URL(resolvingBookmarkData: b, options: [.withoutUI, .withoutMounting], bookmarkDataIsStale: &stale),
              FileManager.default.fileExists(atPath: url.path), !url.pathComponents.contains(".Trash") else { return nil }
        return url
    }

    public static func load(_ defaults: UserDefaults, _ key: String) -> RecentList {
        var list = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(RecentList.self, from: $0) } ?? RecentList()
        list.items.removeAll { $0.path.hasPrefix("/private/tmp/") || $0.path.hasPrefix("/tmp/") }   // macOS empties these folders
        return list
    }
    public func save(_ defaults: UserDefaults, _ key: String) { defaults.set(try? JSONEncoder().encode(self), forKey: key) }
}
