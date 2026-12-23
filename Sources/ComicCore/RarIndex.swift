import Foundation

/// Reads the headers of a RAR archive without unpacking anything.
///
/// In an archive that is not "solid", every page is packed independently. Knowing where a page's block
/// starts lets us hand libarchive a miniature archive holding just that page, instead of making it walk
/// through everything before it.
struct RarIndex: Sendable {
    enum Version: Sendable { case rar4, rar5 }
    var version: Version
    var entries: [ArchiveEntry] = []
    var isSolid = false
    /// Length of the signature plus main header, which the miniature archive must start with.
    var prologue = 0

    static let signature4: [UInt8] = [0x52, 0x61, 0x72, 0x21, 0x1a, 7, 0]
    static let signature5: [UInt8] = [0x52, 0x61, 0x72, 0x21, 0x1a, 7, 1, 0]
    /// End-of-archive blocks. RAR5 decoding drops the last stretch of data without one.
    private static let end4: [UInt8] = [0xc4, 0x3d, 0x7b, 0, 0x40, 7, 0]
    private static let end5: [UInt8] = [0x1d, 0x77, 0x56, 0x51, 3, 5, 4, 0]

    init(file: ByteFile, version: Version) throws {
        self.version = version
        switch version {
        case .rar4: try scan4(file)
        case .rar5: try scan5(file)
        }
        guard prologue > 0 else { throw ComicError.damaged("the RAR header is missing") }
    }

    private mutating func scan5(_ file: ByteFile) throws {
        var pos = 8, ordinal = 0
        while pos + 7 <= file.size {
            var c = ByteCursor(try file.read(at: pos, count: 4096), at: 4)
            let length = try c.vint()
            guard length > 0, length <= 2 << 20 else { throw ComicError.damaged("a RAR header has an impossible size") }
            let end = c.i + length
            if end > c.bytes.count { c = ByteCursor(try file.read(at: pos, count: end), at: c.i) }
            let type = try c.vint(), flags = try c.vint()
            let extra = flags & 1 != 0 ? try c.vint() : 0
            let dataSize = flags & 2 != 0 ? try c.vint() : 0
            guard dataSize <= file.size else { throw ComicError.damaged("a RAR part has an impossible size") }
            let data = pos + end
            switch type {
            case 1:
                let archive = try c.vint()
                if archive & 1 != 0 { throw ComicError.unsupported("a RAR split across several files") }
                isSolid = archive & 4 != 0
                prologue = data
            case 2:
                let fileFlags = try c.vint(), size = try c.vint()
                _ = try c.vint()
                if fileFlags & 2 != 0 { try c.skip(4) }
                let crc = fileFlags & 4 != 0 ? UInt32(try c.le(4)) : nil
                let compression = try c.vint()
                _ = try c.vint()
                let name = decodeName(try c.take(try c.vint()))
                if extra > 0, extra < end {
                    var x = ByteCursor(Data(c.bytes[max(0, end - extra)..<min(end, c.bytes.count)]))
                    while x.i < x.bytes.count {
                        let recordLength = try x.vint()
                        guard recordLength <= x.bytes.count else { break }
                        let next = x.i + recordLength
                        if try x.vint() == 1 { throw ComicError.encrypted }
                        x.i = next
                    }
                }
                if fileFlags & 1 == 0 {
                    if compression & 64 != 0 { isSolid = true }
                    entries.append(ArchiveEntry(name: name, size: size, crc: crc, packedSize: dataSize, headerOffset: pos,
                                                dataOffset: data, method: (compression >> 7) & 7, ordinal: ordinal))
                }
                ordinal += 1
            case 4: throw ComicError.encrypted
            case 5: return
            default: break
            }
            pos = data + dataSize
        }
    }

    private mutating func scan4(_ file: ByteFile) throws {
        var pos = 7, ordinal = 0
        while pos + 7 <= file.size {
            var c = ByteCursor(try file.read(at: pos, count: 4096), at: 2)
            let type = try c.u8(), flags = try c.le(2), length = try c.le(2)
            guard length >= 7 else { throw ComicError.damaged("a RAR header has an impossible size") }
            if length > c.bytes.count { c = ByteCursor(try file.read(at: pos, count: length), at: 7) }
            var dataSize = 0
            switch type {
            case 0x73:
                if flags & 1 != 0 { throw ComicError.unsupported("a RAR split across several files") }
                if flags & 0x80 != 0 { throw ComicError.encrypted }
                isSolid = flags & 8 != 0
                prologue = pos + length
            case 0x74:
                var packed = try c.le(4), size = try c.le(4)
                try c.skip(1)
                let crc = UInt32(try c.le(4))
                try c.skip(5)
                let method = Int(try c.u8()) - 0x30, nameLength = try c.le(2)
                try c.skip(4)
                if flags & 0x100 != 0 {
                    let hp = try c.le(4), hs = try c.le(4)
                    guard hp < 1 << 20, hs < 1 << 20 else { throw ComicError.damaged("a RAR part has an impossible size") }
                    packed += hp << 32; size += hs << 32
                }
                // Old RARs may append a compressed Unicode name after a zero byte; the plain part is enough for ordering.
                let raw = try c.take(nameLength).prefix { $0 != 0 }
                dataSize = packed
                if flags & 0xe0 != 0xe0 {
                    if flags & 4 != 0 { throw ComicError.encrypted }
                    if flags & 0x10 != 0 { isSolid = true }
                    entries.append(ArchiveEntry(name: decodeName(Array(raw)).replacingOccurrences(of: "\\", with: "/"), size: size, crc: crc,
                                                packedSize: packed, headerOffset: pos, dataOffset: pos + length, method: method, ordinal: ordinal))
                }
                ordinal += 1
            case 0x7b: return
            default:
                if flags & 0x8000 != 0 { dataSize = try c.le(4) }
            }
            pos += length + dataSize
        }
    }

    /// The first `count` bytes of a page, or fewer, without unpacking the rest. Nil for packed RAR4 pages: macOS's reader
    /// unpacks those in one go, so there is nothing to save.
    func start(of e: ArchiveEntry, count: Int, from file: ByteFile) throws -> Data? {
        let packed = min(count, e.packedSize)
        if e.method == 0 { return try file.read(at: e.dataOffset, count: packed) }
        if version == .rar4 { return nil }
        var mini = try file.read(at: 0, count: prologue)
        mini.append(try file.read(at: e.headerOffset, count: e.dataOffset - e.headerOffset + packed))
        return try LibArchive.firstEntry(of: mini, size: min(count, e.size))
    }

    func read(_ e: ArchiveEntry, from file: ByteFile) throws -> Data {
        guard e.size <= largestAllowedPage, e.packedSize <= largestAllowedPage else { throw ComicError.damaged("a page claims an impossible size") }
        if e.method == 0 { return try file.read(at: e.dataOffset, count: e.packedSize) }
        var mini = try file.read(at: 0, count: prologue)
        mini.append(try file.read(at: e.headerOffset, count: e.dataOffset - e.headerOffset + e.packedSize))
        mini.append(contentsOf: version == .rar4 ? Self.end4 : Self.end5)
        return try LibArchive.firstEntry(of: mini, size: e.size)
    }
}
