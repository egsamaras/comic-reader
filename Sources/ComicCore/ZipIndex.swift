import Foundation
import Compression

/// One stored file inside an archive.
struct ArchiveEntry: Sendable {
    var name: String
    var size: Int
    var crc: UInt32?
    var packedSize = 0
    /// Where this entry's own header starts.
    var headerOffset = 0
    /// Where its packed bytes start (RAR only; ZIP finds this when reading).
    var dataOffset = 0
    var method = 0
    /// Position in the archive, for formats read front to back.
    var ordinal = 0
}

/// Refuses absurd sizes from a malformed or hostile header before allocating memory for them.
let largestAllowedPage = 512 << 20

enum ZipIndex {
    static func entries(in file: ByteFile) throws -> [ArchiveEntry] {
        let tailLength = min(file.size, 65_557)
        let tailStart = file.size - tailLength
        let tail = [UInt8](try file.read(at: tailStart, count: tailLength))
        guard tail.count >= 22,
              let eocd = stride(from: tail.count - 22, through: 0, by: -1).first(where: {
                  tail[$0] == 0x50 && tail[$0 + 1] == 0x4b && tail[$0 + 2] == 5 && tail[$0 + 3] == 6
              }) else { throw ComicError.damaged("the ZIP directory is missing") }
        var c = ByteCursor(Data(tail), at: eocd + 10)
        var count = try c.le(2), length = try c.le(4), start = try c.le(4)

        // ZIP64, for archives over 4 GB.
        if count == 0xffff || length == 0xffff_ffff || start == 0xffff_ffff, eocd + tailStart >= 20 {
            var loc = ByteCursor(try file.read(at: eocd + tailStart - 20, count: 20))
            if try loc.le(4) == 0x0706_4b50 {
                try loc.skip(4)
                var z = ByteCursor(try file.read(at: try loc.le(8), count: 56))
                guard try z.le(4) == 0x0606_4b50 else { throw ComicError.damaged("the ZIP64 directory is missing") }
                try z.skip(28)
                count = try z.le(8); length = try z.le(8); start = try z.le(8)
            }
        }
        guard start <= file.size, length <= file.size - start else { throw ComicError.damaged("the ZIP directory is cut short") }

        var d = ByteCursor(try file.read(at: start, count: length))
        var out: [ArchiveEntry] = []
        for n in 0..<count {
            guard d.i + 46 <= d.bytes.count, try d.le(4) == 0x0201_4b50 else { break }
            try d.skip(4)
            let flags = try d.le(2), method = try d.le(2)
            try d.skip(4)
            let crc = UInt32(try d.le(4))
            var packed = try d.le(4), size = try d.le(4)
            let nameLength = try d.le(2), extraLength = try d.le(2), commentLength = try d.le(2)
            try d.skip(8)
            var offset = try d.le(4)
            let name = decodeName(try d.take(nameLength))
            var x = ByteCursor(Data(try d.take(extraLength)))
            try d.skip(commentLength)
            while x.i + 4 <= x.bytes.count {
                let id = try x.le(2), len = try x.le(2), next = x.i + len
                if id == 1 {
                    if size == 0xffff_ffff { size = try x.le(8) }
                    if packed == 0xffff_ffff { packed = try x.le(8) }
                    if offset == 0xffff_ffff { offset = try x.le(8) }
                }
                x.i = next
            }
            if name.hasSuffix("/") { continue }
            if flags & 1 != 0 { throw ComicError.encrypted }
            out.append(ArchiveEntry(name: name, size: size, crc: crc, packedSize: packed, headerOffset: offset, method: method, ordinal: n))
        }
        return out
    }

    /// The first `count` bytes of a page, or fewer, without unpacking the rest.
    static func start(of e: ArchiveEntry, count: Int, from file: ByteFile) throws -> Data {
        var h = ByteCursor(try file.read(at: e.headerOffset, count: 30))
        guard try h.le(4) == 0x0403_4b50 else { throw ComicError.damaged("a page header is missing") }
        h.i = 26
        let start = e.headerOffset + 30 + (try h.le(2)) + (try h.le(2))
        let packed = try file.read(at: start, count: min(count, e.packedSize))
        if e.method == 0 || packed.isEmpty { return packed }
        var out = Data(count: count)
        let n: Int = out.withUnsafeMutableBytes { o in
            packed.withUnsafeBytes { p in
                let to = o.bindMemory(to: UInt8.self).baseAddress!, from = p.bindMemory(to: UInt8.self).baseAddress!
                var s = compression_stream(dst_ptr: to, dst_size: 0, src_ptr: from, src_size: 0, state: nil)
                guard compression_stream_init(&s, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else { return 0 }
                defer { compression_stream_destroy(&s) }
                s.dst_ptr = to; s.dst_size = count; s.src_ptr = from; s.src_size = packed.count
                while s.dst_size > 0, s.src_size > 0, compression_stream_process(&s, 0) == COMPRESSION_STATUS_OK {}
                return count - s.dst_size
            }
        }
        return out.prefix(n)
    }

    static func read(_ e: ArchiveEntry, from file: ByteFile) throws -> Data {
        guard e.size <= largestAllowedPage, e.packedSize <= largestAllowedPage else { throw ComicError.damaged("a page claims an impossible size") }
        var h = ByteCursor(try file.read(at: e.headerOffset, count: 30))
        guard try h.le(4) == 0x0403_4b50 else { throw ComicError.damaged("a page header is missing") }
        h.i = 26
        let start = e.headerOffset + 30 + (try h.le(2)) + (try h.le(2))
        let packed = try file.read(at: start, count: e.packedSize)
        if e.method == 0 { return packed }
        guard e.size > 0, !packed.isEmpty else { return Data() }
        var out = Data(count: e.size)
        let n = out.withUnsafeMutableBytes { o in
            packed.withUnsafeBytes { p in
                compression_decode_buffer(o.bindMemory(to: UInt8.self).baseAddress!, e.size,
                                          p.bindMemory(to: UInt8.self).baseAddress!, packed.count, nil, COMPRESSION_ZLIB)
            }
        }
        return n == e.size ? out : out.prefix(n)
    }
}
