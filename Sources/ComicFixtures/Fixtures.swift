import Foundation
import CoreGraphics
import CoreText
import ImageIO
import UniformTypeIdentifiers
import Compression
import CArchive

/// Generates numbered, solid-colour test pages and packs them into archives.
public enum Fixtures {
    public struct File: Sendable {
        public var name: String, data: Data
        public init(_ name: String, _ data: Data) { self.name = name; self.data = data }
    }

    // MARK: Pictures

    /// A flat colour with a big number and a marked border, so cropping or a wrong page is obvious.
    public static func page(_ number: Int, width: Int = 400, height: Int = 600, type: UTType = .jpeg, noisy: Bool = false, label: String? = nil) -> Data {
        let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        let w = CGFloat(width), h = CGFloat(height), unit = min(w, h)
        let hue = CGFloat((number * 47) % 360) / 60, x = 1 - abs(hue.truncatingRemainder(dividingBy: 2) - 1)
        let rgb: (CGFloat, CGFloat, CGFloat) = [(1, x, 0), (x, 1, 0), (0, 1, x), (0, x, 1), (x, 0, 1), (1, 0, x)][Int(hue)]
        c.setFillColor(red: 0.25 + rgb.0 * 0.45, green: 0.25 + rgb.1 * 0.45, blue: 0.25 + rgb.2 * 0.45, alpha: 1)
        c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        if noisy, let p = c.data?.assumingMemoryBound(to: UInt32.self) {
            var seed = UInt32(truncatingIfNeeded: number &* 7919 &+ 1)
            for i in 0..<(c.bytesPerRow / 4 * height) { seed = seed &* 1664525 &+ 1013904223; p[i] ^= (seed >> 8) & 0x003f3f3f }
        }
        c.setStrokeColor(.white); c.setLineWidth(unit / 50)
        c.stroke(CGRect(x: 0, y: 0, width: w, height: h).insetBy(dx: unit / 40, dy: unit / 40))
        text(label ?? "\(number)", size: unit * (label == nil ? 0.45 : 0.12), at: CGPoint(x: w / 2, y: h / 2), in: c)
        text("top left", size: unit * 0.05, at: CGPoint(x: unit * 0.17, y: h - unit * 0.09), in: c)
        text("bottom right", size: unit * 0.05, at: CGPoint(x: w - unit * 0.21, y: unit * 0.08), in: c)
        text("\(width) x \(height)", size: unit * 0.05, at: CGPoint(x: w / 2, y: h * 0.2), in: c)
        return encode(c.makeImage()!, as: type)
    }

    private static func text(_ s: String, size: CGFloat, at p: CGPoint, in c: CGContext) {
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, size, nil)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor.white,
        ]))
        let b = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
        c.textPosition = CGPoint(x: p.x - b.width / 2, y: p.y - size * 0.35)
        CTLineDraw(line, c)
    }

    public static func encode(_ image: CGImage, as type: UTType) -> Data {
        let out = NSMutableData()
        let d = CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(d, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        CGImageDestinationFinalize(d)
        return out as Data
    }

    private static func crc(_ d: Data) -> UInt32 { d.withUnsafeBytes { carchive_crc32($0.baseAddress, $0.count) } }

    // MARK: PDF

    /// One picture filling each page. `points` is the size of the page on paper, which says nothing about its pixels.
    public static func pdf(_ pictures: [Data], points: [CGSize], password: String? = nil, crop: CGRect? = nil) -> Data {
        let out = NSMutableData()
        var box = CGRect(origin: .zero, size: points[0])
        let options = password.map { [kCGPDFContextUserPassword: $0, kCGPDFContextOwnerPassword: "owner"] as CFDictionary }
        let c = CGContext(consumer: CGDataConsumer(data: out)!, mediaBox: &box, options)!
        for (p, size) in Swift.zip(pictures, points) {
            var media = CGRect(origin: .zero, size: size), info: [CFString: Any] = [kCGPDFContextMediaBox: Data(bytes: &media, count: MemoryLayout<CGRect>.size)]
            if var crop { info[kCGPDFContextCropBox] = Data(bytes: &crop, count: MemoryLayout<CGRect>.size) }
            c.beginPDFPage(info as CFDictionary)
            c.draw(CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithData(p as CFData, nil)!, 0, nil)!, in: media)
            c.endPDFPage()
        }
        c.closePDF()
        return out as Data
    }

    // MARK: Archives

    public static func zip(_ files: [File], deflate: Bool = true) -> Data {
        var out = Data(), directory = Data()
        for f in files {
            var body = f.data, method = 0
            if deflate, f.data.count > 64 {
                var packed = Data(count: f.data.count + 1024)
                let n = packed.withUnsafeMutableBytes { o in f.data.withUnsafeBytes { i in
                    compression_encode_buffer(o.bindMemory(to: UInt8.self).baseAddress!, o.count, i.bindMemory(to: UInt8.self).baseAddress!, i.count, nil, COMPRESSION_ZLIB)
                } }
                if n > 0 { body = packed.prefix(n); method = 8 }
            }
            let name = Data(f.name.utf8), offset = out.count
            var common = Data()
            common.le(20, 2); common.le(0x800, 2); common.le(method, 2); common.le(0, 4); common.le(Int(crc(f.data)), 4)
            common.le(body.count, 4); common.le(f.data.count, 4); common.le(name.count, 2)
            out.le(0x0403_4b50, 4); out.append(common); out.le(0, 2); out.append(name); out.append(body)
            directory.le(0x0201_4b50, 4); directory.le(20, 2); directory.append(common)
            directory.le(0, 2); directory.le(0, 2); directory.le(0, 2); directory.le(0, 2); directory.le(0, 4); directory.le(offset, 4)
            directory.append(name)
        }
        let start = out.count
        out.append(directory)
        out.le(0x0605_4b50, 4); out.le(0, 4); out.le(files.count, 2); out.le(files.count, 2); out.le(directory.count, 4); out.le(start, 4); out.le(0, 2)
        return out
    }

    /// Uncompressed ("stored") RAR4. Compressed RARs can only be made by WinRAR's own tool.
    public static func rar4(_ files: [File], solid: Bool = false) -> Data {
        func block(type: UInt8, flags: Int, body: Data) -> Data {
            var h = Data([type])
            h.le(flags, 2); h.le(7 + body.count, 2); h.append(body)
            var out = Data()
            out.le(Int(crc(h) & 0xffff), 2); out.append(h)
            return out
        }
        var out = Data([0x52, 0x61, 0x72, 0x21, 0x1a, 7, 0])
        out.append(block(type: 0x73, flags: solid ? 8 : 0, body: Data(count: 6)))
        for f in files {
            var b = Data()
            let name = Data(f.name.replacingOccurrences(of: "/", with: "\\").utf8)
            b.le(f.data.count, 4); b.le(f.data.count, 4); b.append(3); b.le(Int(crc(f.data)), 4); b.le(0x5821_0000, 4)
            b.append(20); b.append(0x30); b.le(name.count, 2); b.le(0x81a4, 4); b.append(name)
            out.append(block(type: 0x74, flags: 0x8000, body: b)); out.append(f.data)
        }
        out.append(contentsOf: [0xc4, 0x3d, 0x7b, 0, 0x40, 7, 0])
        return out
    }

    public static func rar5(_ files: [File], solid: Bool = false) -> Data {
        func block(_ body: Data) -> Data {
            var h = Data()
            h.vint(body.count); h.append(body)
            var out = Data()
            out.le(Int(crc(h)), 4); out.append(h)
            return out
        }
        var out = Data([0x52, 0x61, 0x72, 0x21, 0x1a, 7, 1, 0])
        var main = Data()
        main.vint(1); main.vint(0); main.vint(solid ? 4 : 0)
        out.append(block(main))
        for f in files {
            var b = Data()
            let name = Data(f.name.utf8)
            b.vint(2); b.vint(2); b.vint(f.data.count); b.vint(4); b.vint(f.data.count); b.vint(0x81a4)
            b.le(Int(crc(f.data)), 4); b.vint(0); b.vint(1); b.vint(name.count); b.append(name)
            out.append(block(b)); out.append(f.data)
        }
        out.append(contentsOf: [0x1d, 0x77, 0x56, 0x51, 3, 5, 4, 0])
        return out
    }

    /// 7-Zip, made with the bsdtar that ships with macOS.
    public static func sevenZip(_ files: [File], to url: URL) throws {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temp) }
        try folder(files, at: temp)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/bsdtar")
        p.arguments = ["--format", "7zip", "-cf", url.path, "-C", temp.path] + files.map(\.name)
        try p.run(); p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw CocoaError(.fileWriteUnknown) }
    }

    public static func folder(_ files: [File], at url: URL) throws {
        for f in files {
            let u = url.appendingPathComponent(f.name)
            try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try f.data.write(to: u)
        }
    }

    public static func parallelPages(_ count: Int, make: @escaping @Sendable (Int) -> File) -> [File] {
        let box = Box(count)
        DispatchQueue.concurrentPerform(iterations: count) { i in
            let f = make(i + 1)
            box.lock.withLock { box.files[i] = f }
        }
        return box.files.compactMap { $0 }
    }
    private final class Box: @unchecked Sendable {
        let lock = NSLock(); var files: [File?]
        init(_ n: Int) { files = Array(repeating: nil, count: n) }
    }

    /// The awkward cases: natural ordering, nested folders, Mac junk, a spread, mixed sizes and formats, a corrupt image.
    public static func awkward() -> [File] {
        [
            File("ch10/page 1.jpg", page(9, label: "9: ch10/page 1")),
            File("ch2/page 10.jpg", page(8, label: "8: ch2/page 10")),
            File("ch2/page 9.png", page(7, width: 500, height: 500, type: .png, label: "7: ch2/page 9 png")),
            File("ch2/page 2.jpg", page(6, width: 1200, height: 900, label: "6: double-width spread")),
            File("ch1/10.jpg", page(5, width: 900, height: 1400, label: "5: ch1/10")),
            File("ch1/4.jpg", Data("this is not a picture".utf8)),
            File("ch1/3.heic", page(3, type: .heic, label: "3: heic")),
            File("ch1/2.jpg", page(2, width: 300, height: 1000, label: "2: tall")),
            File("ch1/1.jpg", page(1, width: 1988, height: 3056, label: "1: ch1/1")),
            File("__MACOSX/ch1/._1.jpg", Data([0, 5, 22, 7])),
            File("ch1/.hidden.jpg", page(99)),
            File(".DS_Store", Data([1, 2, 3])),
            File("ComicInfo.xml", Data("<ComicInfo/>".utf8)),
            File("credits.txt", Data("notes".utf8)),
        ]
    }
    public static let awkwardOrder = ["ch1/1.jpg", "ch1/2.jpg", "ch1/3.heic", "ch1/4.jpg", "ch1/10.jpg", "ch2/page 2.jpg", "ch2/page 9.png", "ch2/page 10.jpg", "ch10/page 1.jpg"]
}

private extension Data {
    mutating func le(_ v: Int, _ n: Int) { for k in 0..<n { append(UInt8(truncatingIfNeeded: v >> (8 * k))) } }
    mutating func vint(_ v: Int) {
        var v = v
        repeat { append(UInt8(v & 0x7f) | (v > 0x7f ? 0x80 : 0)); v >>= 7 } while v > 0
    }
}
