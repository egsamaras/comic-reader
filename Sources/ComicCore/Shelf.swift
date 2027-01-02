import Foundation

/// A comic file in one of the folders on the bookshelf.
public struct ShelfComic: Identifiable, Hashable, Sendable {
    public let url: URL
    public let size: Int
    public let modified: Double
    /// Kept in iCloud only. Looking inside would download it, so its cover waits until it is opened.
    public let isInCloud: Bool
    public var id: String { url.path }
    public var fullName: String { url.deletingPathExtension().lastPathComponent }
    public var title: String { Self.shortTitle(fullName) }

    public init(url: URL, size: Int, modified: Double, isInCloud: Bool = false) { self.url = url; self.size = size; self.modified = modified; self.isInCloud = isInCloud }

    /// A file name without what scanners add in brackets. A year and a count such as "(of 5)" stay.
    public static func shortTitle(_ name: String) -> String {
        var out = "", inside = "", closing: Character?
        for c in name {
            if let close = closing {
                inside.append(c)
                guard c == close else { continue }
                let words = inside.dropFirst().dropLast().trimmingCharacters(in: .whitespaces)
                if close == ")", words.wholeMatch(of: /(1[89]|20)\d\d(\s*-\s*\d{2,4})?|of \d+/.ignoresCase()) != nil { out += inside }
                closing = nil; inside = ""
            } else if c == "(" { closing = ")"; inside = "(" } else if c == "[" { closing = "]"; inside = "[" } else { out.append(c) }
        }
        out += inside   // a bracket that is never closed is part of the name
        let tidy = out.replacing("_", with: " ").split(separator: " ").joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " -"))
        return tidy.isEmpty ? name : tidy
    }
}

/// Some of the comics on the shelf, in Finder's order: those of one folder, or of one series.
public struct ShelfSection: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    /// The name of the folder inside the chosen one; nil for the chosen one itself.
    public var folder: String?
    public var comics: [ShelfComic]
    public init(id: String, title: String, folder: String? = nil, comics: [ShelfComic]) { self.id = id; self.title = title; self.folder = folder; self.comics = comics }
}

public enum ShelfScan {
    private static let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .fileSizeKey, .contentModificationDateKey, .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]

    /// A comic by itself, wherever it is. Nil when it is not there.
    public static func comic(at u: URL) -> ShelfComic? { (try? u.resourceValues(forKeys: keys)).map { comic(u, $0) } }
    private static func comic(_ u: URL, _ v: URLResourceValues) -> ShelfComic {
        ShelfComic(url: u, size: v.fileSize ?? 0, modified: v.contentModificationDate?.timeIntervalSinceReferenceDate ?? 0, isInCloud: v.isUbiquitousItem == true && v.ubiquitousItemDownloadingStatus == .notDownloaded)
    }

    /// Every comic in a folder and the folders inside it, one section for each folder that holds any.
    /// Only .cbz, .cbr and .cb7 files are looked at; nothing is opened. Throws when the folder itself cannot be read.
    public static func sections(in root: URL) throws -> [ShelfSection] {
        do { _ = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) } catch { throw ComicError.noPermission }
        guard let walk = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles, .skipsPackageDescendants], errorHandler: { _, _ in true }) else { throw ComicError.noPermission }
        var folders: [String: [ShelfComic]] = [:]
        for case let u as URL in walk where Neighbours.isComic(u) {
            guard let v = try? u.resourceValues(forKeys: keys), v.isRegularFile == true else { continue }
            folders[u.deletingLastPathComponent().path, default: []].append(comic(u, v))
        }
        let base = root.resolvingSymlinksInPath().path
        func inside(_ path: String) -> String {
            let p = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
            return p == base ? "" : String(p.dropFirst(base.count + 1))
        }
        return folders.map { path, comics in
            ShelfSection(id: path, title: ([root.lastPathComponent] + inside(path).split(separator: "/").map(String.init)).joined(separator: " › "),
                         folder: inside(path).split(separator: "/").last.map(String.init),
                         comics: comics.sorted { $0.url.lastPathComponent.localizedStandardCompare($1.url.lastPathComponent) == .orderedAscending })
        }.sorted { NaturalOrder.precedes(inside($0.id), inside($1.id)) }
    }
}

/// What is known about a comic on the shelf from the one time it was looked at.
public struct ShelfEntry: Codable, Equatable, Sendable {
    public var size: Int, modified: Double
    /// Ties the comic to its reading progress and its cover. Nil when the file could not be read.
    public var key: String?
    public var pages = 0
    public var hasCover = false
    func fits(_ c: ShelfComic) -> Bool { size == c.size && abs(modified - c.modified) < 0.001 }
}

/// Small covers and what belongs to them, so that a comic is looked at once and not each time the shelf is shown.
/// Everything here can be thrown away and made again.
public final class ShelfStore: @unchecked Sendable {
    public static let coverSize = CGSize(width: 360, height: 520)
    public let folder: URL
    private let lock = NSLock()
    private var entries: [String: ShelfEntry]
    private var index: URL { folder.appendingPathComponent("index.json") }

    /// Reads one small file, so make this off the main thread.
    public init(folder: URL) {
        self.folder = folder
        entries = (try? JSONDecoder().decode([String: ShelfEntry].self, from: Data(contentsOf: folder.appendingPathComponent("index.json")))) ?? [:]
    }

    public func entry(_ c: ShelfComic) -> ShelfEntry? { lock.withLock { entries[c.id].flatMap { $0.fits(c) ? $0 : nil } } }
    public func cover(_ key: String) -> URL { folder.appendingPathComponent(key + ".jpg") }

    /// Opens the comic, counts its pages and keeps a small picture of its cover. The comic is only read.
    public func look(at c: ShelfComic) -> ShelfEntry {
        var e = ShelfEntry(size: c.size, modified: c.modified)
        autoreleasepool {
            guard let comic = try? Comic(url: c.url) else { return }
            e.key = comic.key; e.pages = comic.pages.count
            let file = cover(comic.key)
            if FileManager.default.fileExists(atPath: file.path) { e.hasCover = true; return }   // a second copy, or a file that was renamed
            guard let jpeg = comic.cover(fitting: Self.coverSize)?.jpeg() else { return }
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            e.hasCover = (try? jpeg.write(to: file, options: .atomic)) != nil
        }
        lock.withLock { entries[c.id] = e }
        return e
    }

    public func save() {
        let all = lock.withLock { entries }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(all).write(to: index, options: .atomic)
    }

    /// Forgets comics that are no longer on the shelf, covers included. Touches nothing but this store's own files.
    public func forget(allBut comics: [ShelfComic]) {
        let (gone, kept) = lock.withLock {
            let ids = Set(comics.map(\.id)), gone = entries.filter { !ids.contains($0.key) }
            entries = entries.filter { ids.contains($0.key) }
            return (Set(gone.values.compactMap(\.key)), Set(entries.values.compactMap(\.key)))
        }
        for key in gone.subtracting(kept) { try? FileManager.default.removeItem(at: cover(key)) }
    }
}

/// Moving about the shelf with the arrow keys. Every section is laid out in rows of its own.
public struct ShelfGrid: Equatable, Sendable {
    public struct Place: Hashable, Sendable {
        public var section: Int, item: Int
        public init(_ section: Int, _ item: Int) { self.section = section; self.item = item }
    }
    public enum Move: Sendable { case left, right, up, down }
    /// How many comics each section holds, and how many stand in one of its rows.
    public var sections: [(count: Int, columns: Int)]
    public init(_ sections: [(count: Int, columns: Int)]) { self.sections = sections }
    public static func == (a: Self, b: Self) -> Bool { a.sections.elementsEqual(b.sections) { $0 == $1 } }

    /// The next place, or the same one at the edge of the shelf.
    public func move(_ p: Place, _ m: Move) -> Place {
        guard sections.indices.contains(p.section), p.item < sections[p.section].count else { return first ?? p }
        let here = sections[p.section], columns = max(1, here.columns)
        switch m {
        case .right:
            if p.item + 1 < here.count { return Place(p.section, p.item + 1) }
            return next(p.section, 1).map { Place($0, 0) } ?? p
        case .left:
            if p.item > 0 { return Place(p.section, p.item - 1) }
            return next(p.section, -1).map { Place($0, sections[$0].count - 1) } ?? p
        case .down:
            if p.item + columns < here.count { return Place(p.section, p.item + columns) }
            if p.item / columns < (here.count - 1) / columns { return Place(p.section, here.count - 1) }   // the last row is shorter
            return next(p.section, 1).map { Place($0, min(p.item % columns, max(1, sections[$0].columns) - 1, sections[$0].count - 1)) } ?? p
        case .up:
            if p.item >= columns { return Place(p.section, p.item - columns) }
            return next(p.section, -1).map { s in
                let n = sections[s].count, c = max(1, sections[s].columns), row = (n - 1) / c * c
                return Place(s, min(row + min(p.item % columns, c - 1), n - 1))
            } ?? p
        }
    }
    public var first: Place? { sections.firstIndex { $0.count > 0 }.map { Place($0, 0) } }
    private func next(_ from: Int, _ step: Int) -> Int? {
        var s = from + step
        while sections.indices.contains(s) { if sections[s].count > 0 { return s }; s += step }
        return nil
    }
}

public extension ComicRecord {
    /// Read past its first page.
    var isStarted: Bool { page > 0 || finished == true }
    /// Started, but not read to the end.
    var isUnderWay: Bool { page > 0 && !isFinished }
    /// 0...1
    var progress: Double { pageCount > 0 ? min(1, Double(page + 1) / Double(pageCount)) : 0 }
}
