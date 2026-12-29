import Foundation
import CryptoKit
import CArchive
import ImageIO
import UniformTypeIdentifiers

/// Decides which files inside an archive or folder are pages.
public enum PageFilter {
    /// Every picture format this macOS can decode.
    public static let decodableTypes: Set<String> = Set((CGImageSourceCopyTypeIdentifiers() as? [String]) ?? [])
        .subtracting(["com.adobe.pdf"])
    private static let common: Set<String> = ["jpg", "jpeg", "jpe", "jfif", "png", "gif", "webp", "avif", "heic", "heif", "jxl", "tif", "tiff", "bmp", "jp2"]

    public static func isPage(_ path: String) -> Bool {
        // Some packing tools start every name with "./", which only means "here".
        let parts = path.split(separator: "/").filter { $0 != "." }
        guard let last = parts.last, !parts.contains(where: { $0.hasPrefix(".") || $0.caseInsensitiveCompare("__MACOSX") == .orderedSame }),
              let dot = last.lastIndex(of: ".") else { return false }
        let ext = last[last.index(after: dot)...].lowercased()
        if common.contains(ext) { return true }
        guard let type = UTType(filenameExtension: ext), type.conforms(to: .image) else { return false }
        return decodableTypes.contains(type.identifier)
    }
}

/// An opened comic: an ordered list of pages, each readable on its own.
public final class Comic: Sendable {
    public struct Page: Sendable, Equatable {
        public let name: String
        public let byteCount: Int
        let entry: Int
        /// Stays the same whatever order pages are shown in, and tells apart two files with one name.
        public var id: String { "\(entry) \(name)" }
    }

    private enum Backend: Sendable {
        case zip(ByteFile, [ArchiveEntry])
        case rar(ByteFile, RarIndex)
        case sequential(SequentialArchive)
        case folder([(url: URL, name: String, size: Int)])
        case pdf(PDFPages)
    }

    public let url: URL
    public let pages: [Page]
    /// Identifies the contents, so progress follows a file that is renamed or moved.
    public let key: String
    /// Human-readable description of how pages are reached, for diagnostics.
    public let access: String
    private let backend: Backend

    public var title: String { url.hasDirectoryPath || access == "folder" ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent }

    public init(url: URL) throws {
        self.url = url
        var isFolder: ObjCBool = false
        let names: [(String, Int)]
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder), isFolder.boolValue {
            let files = try Self.images(in: url)
            backend = .folder(files); access = "folder"
            names = files.map { ($0.name, $0.size) }
            key = Self.hash(files.map { "\($0.name)|\($0.size)" }.joined(separator: "\n").data(using: .utf8)!)
        } else {
            let file = try ByteFile(url: url)
            // Trust the contents, not the extension: .cbr files that are really ZIPs are common.
            let magic = [UInt8](try file.read(at: 0, count: 8))
            if magic == RarIndex.signature5 || magic.starts(with: RarIndex.signature4) {
                let index = try RarIndex(file: file, version: magic == RarIndex.signature5 ? .rar5 : .rar4)
                if index.isSolid {
                    let s = try SequentialArchive(file: file)
                    backend = .sequential(s); access = "solid RAR, front to back"
                    names = s.entries.map { ($0.name, $0.size) }
                } else {
                    backend = .rar(file, index); access = index.version == .rar5 ? "RAR5, direct" : "RAR4, direct"
                    names = index.entries.map { ($0.name, $0.size) }
                }
            } else if magic.starts(with: [0x50, 0x4b]) {
                let entries = try ZipIndex.entries(in: file)
                if entries.allSatisfy({ $0.method == 0 || $0.method == 8 }) {
                    backend = .zip(file, entries); access = "ZIP, direct"
                    names = entries.map { ($0.name, $0.size) }
                } else {
                    let s = try SequentialArchive(file: file)
                    backend = .sequential(s); access = "unusual ZIP, front to back"
                    names = s.entries.map { ($0.name, $0.size) }
                }
            } else if magic.starts(with: [0x37, 0x7a, 0xbc, 0xaf, 0x27, 0x1c]) {
                let s = try SequentialArchive(file: file)
                backend = .sequential(s); access = "7-Zip, front to back"
                names = s.entries.map { ($0.name, $0.size) }
            } else if try PDFPages.isPDF(file) {
                let p = try PDFPages(file: file)
                backend = .pdf(p); access = "PDF"
                key = try Self.fingerprint(file)
                pages = (0..<p.count).map { Page(name: "Page \($0 + 1)", byteCount: 0, entry: $0) }
                if pages.isEmpty { throw ComicError.noPages }
                return
            } else {
                throw ComicError.unsupported("it is not a ZIP, RAR or 7-Zip archive, or a PDF")
            }
            key = try Self.fingerprint(file)
        }
        pages = names.enumerated()
            .filter { $0.element.1 > 0 && PageFilter.isPage($0.element.0) }
            .map { Page(name: $0.element.0, byteCount: $0.element.1, entry: $0.offset) }
            .sorted { NaturalOrder.precedes($0.name, $1.name) }
        if pages.isEmpty { throw ComicError.noPages }
    }

    /// What to draw the page from.
    public func source(ofPage index: Int) throws -> PageSource {
        if case .pdf(let p) = backend { return .pdf(p, pages[index].entry) }
        return .picture(try data(forPage: index))
    }

    /// The page's original image file, unpacked in memory only. A PDF has none; use `source`.
    public func data(forPage index: Int) throws -> Data {
        let n = pages[index].entry
        switch backend {
        case .zip(let file, let entries): return try ZipIndex.read(entries[n], from: file)
        case .rar(let file, let index): return try index.read(index.entries[n], from: file)
        case .sequential(let s): return try s.read(s.entries[n])
        case .folder(let files): return try Data(contentsOf: files[n].url, options: .mappedIfSafe)
        case .pdf: throw ComicError.unsupported("a PDF page is not an image file")
        }
    }

    /// The size of every page's picture, nil for any that cannot be read. Reads only the start of each file where the
    /// archive allows it. Archives that must be read front to back take as long as unpacking them whole.
    public func pageSizes() -> [CGSize?] {
        if case .pdf(let p) = backend { return p.sizes() }
        final class Out: @unchecked Sendable { let lock = NSLock(); var sizes: [CGSize?]; init(_ n: Int) { sizes = .init(repeating: nil, count: n) } }
        let out = Out(pages.count)
        @Sendable func measure(_ i: Int) {
            autoreleasepool {
                let size = (try? start(ofPage: i, count: 1 << 16)).flatMap { $0 }.flatMap(ImageDecoder.size) ?? (try? data(forPage: i)).flatMap(ImageDecoder.size)
                out.lock.withLock { out.sizes[i] = size }
            }
        }
        if case .sequential = backend { pages.indices.sorted { pages[$0].entry < pages[$1].entry }.forEach(measure) }
        else { DispatchQueue.concurrentPerform(iterations: pages.count, execute: measure) }
        return out.sizes
    }

    private func start(ofPage index: Int, count: Int) throws -> Data? {
        let n = pages[index].entry
        switch backend {
        case .zip(let file, let entries): return try ZipIndex.start(of: entries[n], count: count, from: file)
        case .rar(let file, let index): return try index.start(of: index.entries[n], count: count, from: file)
        case .sequential, .folder, .pdf: return nil
        }
    }

    /// Strict check used by comictool and tests: right length and, where the archive records one, right checksum.
    public func verify(page index: Int) throws {
        if case .pdf(let p) = backend { if p.size(pages[index].entry) == nil { throw ComicError.damaged("the page cannot be read") }; return }
        let data = try data(forPage: index), n = pages[index].entry
        guard data.count == pages[index].byteCount else { throw ComicError.damaged("got \(data.count) of \(pages[index].byteCount) bytes") }
        let crc: UInt32? = switch backend {
        case .zip(_, let entries): entries[n].crc
        case .rar(_, let index): index.entries[n].crc
        default: nil
        }
        if let crc, data.withUnsafeBytes({ carchive_crc32($0.baseAddress, $0.count) }) != crc { throw ComicError.damaged("checksum mismatch") }
    }

    private static func images(in folder: URL) throws -> [(url: URL, name: String, size: Int)] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey]
        var failure: Error?
        guard let walk = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants],
                                                        errorHandler: { _, e in failure = failure ?? e; return true }) else { throw ComicError.noPermission }
        let base = folder.standardizedFileURL.pathComponents.count
        var out: [(url: URL, name: String, size: Int)] = []
        for case let u as URL in walk {
            let name = u.standardizedFileURL.pathComponents.dropFirst(base).joined(separator: "/")
            guard PageFilter.isPage(name), let v = try? u.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { continue }
            out.append((u, name, v.fileSize ?? 0))
        }
        if out.isEmpty, failure != nil { throw ComicError.noPermission }
        return out.sorted { $0.name < $1.name }
    }

    private static func fingerprint(_ file: ByteFile) throws -> String {
        let chunk = 1 << 16
        var d = Data("\(file.size)|".utf8)
        d.append(try file.read(at: 0, count: chunk))
        d.append(try file.read(at: max(0, file.size - chunk), count: chunk))
        return hash(d)
    }

    private static func hash(_ d: Data) -> String {
        SHA256.hash(data: d).prefix(16).map { String(format: "%02x", $0) }.joined()
    }
}

/// Finds the comic before or after one in the same folder. Other file types are never considered.
public enum Neighbours {
    public static let comicExtensions: Set<String> = ["cbz", "cbr", "cb7"]

    public static func isComic(_ url: URL) -> Bool { comicExtensions.contains(url.pathExtension.lowercased()) }

    public static func find(_ step: Int, from url: URL) throws -> URL? {
        let folder = url.deletingLastPathComponent()
        let all: [URL]
        do { all = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles) }
        catch { throw ComicError.noPermission }
        return pick(step, from: url.lastPathComponent, among: all.filter(isComic).map(\.lastPathComponent)).map { folder.appendingPathComponent($0) }
    }

    /// Uses Finder's own name order, since Finder is where the files are browsed.
    static func pick(_ step: Int, from current: String, among names: [String]) -> String? {
        let ordered = Set(names).union([current]).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        guard let i = ordered.firstIndex(of: current), ordered.indices.contains(i + step) else { return nil }
        return ordered[i + step]
    }
}
