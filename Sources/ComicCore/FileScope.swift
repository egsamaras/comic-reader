import Foundation

/// The App Store version runs in Apple's sandbox, where only files the reader has chosen can be opened. macOS lets the app
/// keep that permission in a bookmark, which has to be switched on before the file is used. Outside the sandbox none of this is needed.
public final class FileScope: Sendable {
    public static let isSandboxed = ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil

    public let url: URL
    private let started: Bool

    /// Permission lasts as long as this object.
    init(_ url: URL) { self.url = url; started = Self.isSandboxed && url.startAccessingSecurityScopedResource() }
    deinit { if started { url.stopAccessingSecurityScopedResource() } }

    static func bookmark(_ url: URL) -> Data? { try? url.bookmarkData(options: isSandboxed ? [.withSecurityScope, .securityScopeAllowOnlyReadAccess] : []) }
    static func resolve(_ bookmark: Data) -> FileScope? {
        var stale = false
        return (try? URL(resolvingBookmarkData: bookmark, options: isSandboxed ? [.withSecurityScope, .withoutUI, .withoutMounting] : [.withoutUI, .withoutMounting], bookmarkDataIsStale: &stale)).map(FileScope.init)
    }
}

/// Folders the reader has allowed the sandboxed app to look in, so that it can offer the next comic. Newest first.
public struct AllowedFolders: Codable, Equatable, Sendable {
    public struct Item: Codable, Equatable, Sendable { public var path: String; var bookmark: Data }
    public private(set) var items: [Item] = []
    static let limit = 30

    public init() {}

    public mutating func add(_ folder: URL) {
        guard let b = FileScope.bookmark(folder) else { return }
        items.removeAll { $0.path == folder.path }
        items.insert(Item(path: folder.path, bookmark: b), at: 0)
        items = Array(items.prefix(Self.limit))
    }
    /// Permission for a folder, or for one it is inside.
    public func scope(for folder: URL) -> FileScope? {
        let path = folder.path
        return items.lazy.filter { $0.path == "/" || path == $0.path || path.hasPrefix($0.path + "/") }.compactMap { FileScope.resolve($0.bookmark) }.first
    }

    public static func load(_ defaults: UserDefaults, _ key: String) -> AllowedFolders { defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? Self() }
    public func save(_ defaults: UserDefaults, _ key: String) { defaults.set(try? JSONEncoder().encode(self), forKey: key) }
}
