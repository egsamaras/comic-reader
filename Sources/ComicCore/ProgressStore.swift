import Foundation

/// What is remembered about one comic.
public struct ComicRecord: Codable, Equatable, Sendable {
    public var version = 1
    /// For people reading the file; never used to find the comic.
    public var lastKnownName: String
    public var page: Int
    public var pageName: String
    public var pageCount: Int
    public var fitMode: FitMode
    public var zoom: Double
    public var lastRead: Date
    /// Missing in files written before panel mode existed.
    public var panelMode: Bool?
    /// The panel being read, counted from 0; nil while the whole page is shown.
    public var panel: Int?
    /// The rest is missing in files written before double-page mode existed.
    public var double: Bool?
    /// Where pairing has been shifted: the first page of each such run of pages.
    public var shifted: [String]?
    /// How every page is turned on screen; missing when they are upright.
    public var rotation: Rotation?
    /// Missing when the comic is read left to right.
    public var rightToLeft: Bool?
    /// True once the last page has been on screen, which in double-page mode is not always the page being read.
    public var finished: Bool?

    public init(lastKnownName: String, page: Int, pageName: String, pageCount: Int, fitMode: FitMode, zoom: Double, lastRead: Date = .now,
                panelMode: Bool? = nil, panel: Int? = nil, double: Bool? = nil, shifted: [String]? = nil, rotation: Rotation? = nil, rightToLeft: Bool? = nil, finished: Bool? = nil) {
        self.double = double; self.shifted = shifted; self.rotation = rotation; self.rightToLeft = rightToLeft; self.finished = finished
        self.panelMode = panelMode; self.panel = panel
        self.lastKnownName = lastKnownName; self.page = page; self.pageName = pageName; self.pageCount = pageCount
        self.fitMode = fitMode; self.zoom = zoom; self.lastRead = lastRead
    }

    public var isFinished: Bool { finished ?? (page >= pageCount - 1) }

    /// Finds the saved page by name first, so it survives a change in ordering.
    public func resolvePage(in names: [String]) -> Int {
        if names.indices.contains(page), names[page] == pageName { return page }
        return names.firstIndex(of: pageName) ?? min(max(page, 0), max(names.count - 1, 0))
    }
}

/// One small JSON file per comic, named after the comic's contents. Writes happen in the background
/// and replace the old file in one step, so a crash cannot leave half a record.
public final class RecordStore<Record: Codable & Equatable & Sendable>: @unchecked Sendable {
    public let folder: URL
    /// Told when something could not be written, on a background thread.
    private let onFailure: (@Sendable (Error) -> Void)?
    private let queue = DispatchQueue(label: "progress", qos: .utility)
    private let lock = NSLock()
    private var pending: [String: Record] = [:]

    public init(folder: URL, onFailure: (@Sendable (Error) -> Void)? = nil) { self.folder = folder; self.onFailure = onFailure }

    private func file(_ key: String) -> URL { folder.appendingPathComponent(key + ".json") }

    public func load(_ key: String) -> Record? {
        if let waiting = lock.withLock({ pending[key] }) { return waiting }
        guard let data = try? Data(contentsOf: file(key)) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let r = try? decoder.decode(Record.self, from: data) { return r }
        // Unreadable: set it aside rather than silently overwriting it.
        try? FileManager.default.moveItem(at: file(key), to: folder.appendingPathComponent("\(key).unreadable-\(Int(Date.now.timeIntervalSince1970))"))
        return nil
    }

    public func save(_ record: Record, for key: String) {
        let alreadyQueued = lock.withLock { pending.updateValue(record, forKey: key) != nil }
        if !alreadyQueued { queue.asyncAfter(deadline: .now() + 0.3) { [self] in write(key) } }
    }

    /// Finishes every outstanding write. Called when quitting.
    public func flush() {
        for key in lock.withLock({ Array(pending.keys) }) { queue.sync { write(key) } }
    }

    private func write(_ key: String) {
        guard let record = lock.withLock({ pending[key] }) else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try encoder.encode(record).write(to: file(key), options: .atomic)
        } catch { NSLog("Could not save \(folder.lastPathComponent): \(error)"); onFailure?(error) }
        lock.withLock { if pending[key] == record { pending[key] = nil } else { queue.async { [self] in write(key) } } }
    }
}

public typealias ProgressStore = RecordStore<ComicRecord>

public extension RecordStore where Record == ComicRecord {
    static var defaultFolder: URL {
        if let override = ProcessInfo.processInfo.environment["COMICREADER_DATA"] { return URL(fileURLWithPath: override, isDirectory: true) }
        return URL.applicationSupportDirectory.appendingPathComponent("ComicReader", isDirectory: true)
    }
    convenience init(folder: URL = ProgressStore.defaultFolder) { self.init(folder: folder.appendingPathComponent("comics", isDirectory: true), onFailure: nil) }
}
