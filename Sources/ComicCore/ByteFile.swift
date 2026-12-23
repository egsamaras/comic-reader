import Foundation

/// A file opened read-only. Reads never move a shared position, so any thread can read at once,
/// and the open handle keeps working if the file is renamed while being read.
public final class ByteFile: Sendable {
    let fd: Int32
    public let size: Int

    public init(url: URL) throws {
        fd = Darwin.open(url.path, O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else {
            throw errno == EPERM || errno == EACCES ? ComicError.noPermission : ComicError.unreadable(String(cString: strerror(errno)))
        }
        var st = stat()
        guard fstat(fd, &st) == 0 else { close(fd); throw ComicError.unreadable("Could not read the file's size") }
        size = Int(st.st_size)
    }

    deinit { close(fd) }

    /// Reads up to `count` bytes; shorter only at the end of the file.
    public func read(at offset: Int, count: Int) throws -> Data {
        guard offset >= 0, count >= 0, offset <= size else { throw ComicError.damaged("a part points outside the file") }
        let want = min(count, size - offset)
        var out = Data(count: want)
        let got = try out.withUnsafeMutableBytes { buf -> Int in
            var done = 0
            while done < want {
                let n = pread(fd, buf.baseAddress! + done, want - done, off_t(offset + done))
                if n < 0 { if errno == EINTR { continue }; throw ComicError.unreadable(String(cString: strerror(errno))) }
                if n == 0 { break }
                done += n
            }
            return done
        }
        return got == want ? out : out.prefix(got)
    }
}

public enum ComicError: Error, Equatable, LocalizedError {
    case noPermission
    case unreadable(String)
    case unsupported(String)
    case encrypted
    case damaged(String)
    case noPages

    public var errorDescription: String? {
        switch self {
        case .noPermission: "macOS did not allow access to this file. Check Privacy & Security > Files and Folders in System Settings."
        case .unreadable(let why): "The file could not be read: \(why)."
        case .unsupported(let what): "This file is not supported: \(what)."
        case .encrypted: "This archive is password-protected."
        case .damaged(let why): "The archive is damaged: \(why)."
        case .noPages: "There are no images in here."
        }
    }
}

/// Bounds-checked little-endian reader, so a malformed archive throws instead of crashing.
struct ByteCursor {
    let bytes: [UInt8]
    var i: Int
    init(_ data: Data, at i: Int = 0) { bytes = [UInt8](data); self.i = i }

    mutating func u8() throws -> UInt8 {
        guard i >= 0, i < bytes.count else { throw ComicError.damaged("a header is cut short") }
        defer { i += 1 }
        return bytes[i]
    }
    mutating func le(_ n: Int) throws -> Int {
        var v: UInt64 = 0
        for k in 0..<n { v |= UInt64(try u8()) << UInt64(8 * k) }
        guard let r = Int(exactly: v) else { throw ComicError.damaged("an impossible size") }
        return r
    }
    /// RAR5 variable-length integer.
    mutating func vint() throws -> Int {
        var v: UInt64 = 0
        for shift in stride(from: UInt64(0), to: 63, by: 7) {
            let b = try u8()
            v |= UInt64(b & 0x7f) << shift
            if b & 0x80 == 0 {
                guard let r = Int(exactly: v) else { break }
                return r
            }
        }
        throw ComicError.damaged("an impossible number")
    }
    mutating func take(_ n: Int) throws -> [UInt8] {
        guard n >= 0, i >= 0, n <= bytes.count - i else { throw ComicError.damaged("a header is cut short") }
        defer { i += n }
        return Array(bytes[i..<i + n])
    }
    mutating func skip(_ n: Int) throws { _ = try take(n) }
}

func decodeName(_ b: [UInt8]) -> String {
    String(bytes: b, encoding: .utf8) ?? String(bytes: b, encoding: .isoLatin1) ?? "?"
}
