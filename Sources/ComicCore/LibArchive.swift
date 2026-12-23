import Foundation
import CArchive

/// Thin wrapper over the libarchive built into macOS.
enum LibArchive {
    /// libarchive needs a UTF-8 locale to report non-English file names.
    private static let locale: Void = { _ = setlocale(LC_CTYPE, "UTF-8") }()

    static func open(_ start: (OpaquePointer) -> Int32) throws -> OpaquePointer {
        _ = locale
        guard let a = archive_read_new() else { throw ComicError.unreadable("out of memory") }
        _ = archive_read_support_format_rar(a)
        _ = archive_read_support_format_rar5(a)
        _ = archive_read_support_format_7zip(a)
        _ = archive_read_support_format_zip(a)
        guard start(a) == CARCHIVE_OK else {
            defer { archive_read_free(a) }
            throw ComicError.damaged(message(a))
        }
        return a
    }

    static func message(_ a: OpaquePointer) -> String {
        archive_error_string(a).map { String(cString: $0) } ?? "unknown error"
    }

    static func firstEntry(of data: Data, size: Int) throws -> Data {
        try data.withUnsafeBytes { raw in
            let a = try open { archive_read_open_memory($0, raw.baseAddress, raw.count) }
            defer { archive_read_free(a) }
            var e: OpaquePointer?
            guard archive_read_next_header(a, &e) >= CARCHIVE_WARN else { throw ComicError.damaged(message(a)) }
            return try currentEntry(a, size: size)
        }
    }

    /// Returns whatever could be read: a partly damaged picture is still worth showing.
    static func currentEntry(_ a: OpaquePointer, size: Int) throws -> Data {
        guard size > 0 else { return Data() }
        guard size <= largestAllowedPage else { throw ComicError.damaged("a page claims an impossible size") }
        var out = Data(count: size), done = 0
        out.withUnsafeMutableBytes { buf in
            while done < size {
                let n = archive_read_data(a, buf.baseAddress! + done, size - done)
                if n <= 0 { break }
                done += n
            }
        }
        if done == 0 { throw ComicError.damaged(message(a)) }
        return done == size ? out : out.prefix(done)
    }
}

/// Front-to-back reading, for 7-Zip and solid RAR where a page depends on the ones before it.
/// Reading forwards continues from where it was; pages passed on the way are kept in a small bounded cache.
final class SequentialArchive: @unchecked Sendable {
    private let file: ByteFile
    private let lock = NSLock()
    private var handle: OpaquePointer?
    private var next = 0
    private var passed: [(ordinal: Int, data: Data)] = []
    private var isPage: Set<Int> = []
    private static let passedLimit = 64 << 20
    let entries: [ArchiveEntry]

    init(file: ByteFile) throws {
        self.file = file
        let a = try Self.start(file)
        defer { archive_read_free(a) }
        var out: [ArchiveEntry] = [], n = 0
        var e: OpaquePointer?
        while true {
            let r = archive_read_next_header(a, &e)
            if r == CARCHIVE_EOF { break }
            guard r >= CARCHIVE_WARN, let e else {
                if out.isEmpty { throw ComicError.damaged(LibArchive.message(a)) }
                break
            }
            if archive_entry_is_encrypted(e) == 1 { throw ComicError.encrypted }
            let name = (archive_entry_pathname_utf8(e) ?? archive_entry_pathname(e)).map { String(cString: $0) } ?? "\(n)"
            if archive_entry_filetype(e) == S_IFREG {
                out.append(ArchiveEntry(name: name, size: Int(archive_entry_size(e)), ordinal: n))
            }
            n += 1
        }
        entries = out
        isPage = Set(out.filter { PageFilter.isPage($0.name) }.map(\.ordinal))
    }

    deinit { if let handle { archive_read_free(handle) } }

    private static func start(_ file: ByteFile) throws -> OpaquePointer {
        lseek(file.fd, 0, SEEK_SET)
        return try LibArchive.open { archive_read_open_fd($0, file.fd, 1 << 18) }
    }

    func read(_ wanted: ArchiveEntry) throws -> Data {
        lock.lock(); defer { lock.unlock() }
        if let hit = passed.first(where: { $0.ordinal == wanted.ordinal }) { return hit.data }
        if handle == nil || next > wanted.ordinal {
            if let handle { archive_read_free(handle) }
            handle = nil
            handle = try Self.start(file)
            next = 0
        }
        let a = handle!
        var e: OpaquePointer?
        while true {
            guard archive_read_next_header(a, &e) >= CARCHIVE_WARN, let e else {
                archive_read_free(a); handle = nil
                throw ComicError.damaged("a page could not be reached")
            }
            let here = next
            next += 1
            if here == wanted.ordinal {
                let data = try LibArchive.currentEntry(a, size: wanted.size)
                keep(here, data)
                return data
            }
            if isPage.contains(here), let data = try? LibArchive.currentEntry(a, size: Int(archive_entry_size(e))) { keep(here, data) }
        }
    }

    private func keep(_ ordinal: Int, _ data: Data) {
        passed.append((ordinal, data))
        var total = passed.reduce(0) { $0 + $1.data.count }
        while total > Self.passedLimit, passed.count > 1 { total -= passed.removeFirst().data.count }
    }
}
