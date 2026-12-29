import Foundation
import CoreGraphics

/// The pages of a PDF, drawn by macOS itself. A page has no size in pixels of its own, so each gets one here and is then
/// treated like a scanned page of that size.
public final class PDFPages: Sendable {
    /// Without a sharper picture on it, a page is taken to be this tall, or for very tall strips at least this wide: lettering stays clean well beyond a full screen.
    static let height: CGFloat = 3300, width: CGFloat = 1600
    /// Nothing is ever drawn bigger than this many pixels.
    static let largest: CGFloat = 40_000_000

    private let file: ByteFile
    public let count: Int

    init(file: ByteFile) throws {
        self.file = file
        guard let d = Self.open(file) else { throw ComicError.damaged("macOS cannot open this PDF") }
        guard d.isUnlocked else { throw ComicError.encrypted }
        count = d.numberOfPages
    }

    static func isPDF(_ file: ByteFile) throws -> Bool { try file.read(at: 0, count: 1024).range(of: Data("%PDF-".utf8)) != nil }

    /// Opening only reads the PDF's index. Each use gets a copy of its own, which makes drawing on several threads safe and drops whatever macOS unpacked along the way.
    private static func open(_ file: ByteFile) -> CGPDFDocument? {
        var calls = CGDataProviderDirectCallbacks(version: 0, getBytePointer: nil, releaseBytePointer: nil, getBytesAtPosition: { info, out, at, count in
            let file = Unmanaged<ByteFile>.fromOpaque(info!).takeUnretainedValue()
            guard let d = try? file.read(at: Int(at), count: count) else { return 0 }
            d.copyBytes(to: out.assumingMemoryBound(to: UInt8.self), count: d.count)
            return d.count
        }, releaseInfo: { Unmanaged<ByteFile>.fromOpaque($0!).release() })
        return CGDataProvider(directInfo: Unmanaged.passRetained(file).toOpaque(), size: off_t(file.size), callbacks: &calls).flatMap { CGPDFDocument($0) }
    }

    /// The size of every page, nil for any that cannot be read.
    public func sizes() -> [CGSize?] {
        guard let d = Self.open(file) else { return Array(repeating: nil, count: count) }
        return (0..<count).map { n in autoreleasepool { d.page(at: n + 1).flatMap(Shape.init)?.pixels } }
    }
    public func size(_ n: Int) -> CGSize? { Self.open(file)?.page(at: n + 1).flatMap(Shape.init)?.pixels }

    /// Draws a page at the size `scale` asks for (given the page's size, returns a fraction of it).
    public func draw(_ n: Int, scale: (CGSize) -> CGFloat) -> DecodedPage? {
        guard let page = Self.open(file)?.page(at: n + 1), let shape = Shape(page) else { return nil }
        let size = shape.pixels, wanted = min(1, max(scale(size), 0.001))
        let w = max(1, (size.width * wanted).rounded(.up)), h = max(1, (size.height * wanted).rounded(.up))
        guard let c = CGContext(data: nil, width: Int(w), height: Int(h), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        c.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)   // the paper
        c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        c.interpolationQuality = .high
        c.scaleBy(x: w / shape.shown.width, y: h / shape.shown.height)
        c.concatenate(shape.upright)
        c.clip(to: shape.box)
        c.drawPDFPage(page)
        return c.makeImage().map { DecodedPage(image: $0, pageSize: size, scale: wanted) }
    }

    /// Which part of a PDF page is shown, which way up, and how many pixels it is worth.
    private struct Shape {
        let box: CGRect, shown: CGSize, pixels: CGSize
        /// Turns the box the way the PDF says it is to be read, with its corner at zero.
        let upright: CGAffineTransform

        init?(_ page: CGPDFPage) {
            let media = page.getBoxRect(.mediaBox).standardized, crop = page.getBoxRect(.cropBox).standardized.intersection(media)
            let b = crop.isNull || crop.isEmpty ? media : crop
            guard b.width > 0, b.height > 0, b.width.isFinite, b.height.isFinite else { return nil }
            let turn = switch ((Int(page.rotationAngle) % 360) + 360) % 360 {
            case 90: CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: b.width)
            case 180: CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: b.width, ty: b.height)
            case 270: CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: b.height, ty: 0)
            default: CGAffineTransform.identity
            }
            box = b
            upright = turn.translatedBy(x: -b.minX, y: -b.minY)
            shown = b.applying(upright).size
            let long = max(b.width, b.height), short = min(b.width, b.height)
            var k = max(PDFPages.height / shown.height, PDFPages.width / shown.width)
            for i in Self.pictures(on: page) { k = max(k, min(max(i.width, i.height) / long, min(i.width, i.height) / short)) }
            k = min(k, (PDFPages.largest / (b.width * b.height)).squareRoot())
            pixels = CGSize(width: max(1, (shown.width * k).rounded()), height: max(1, (shown.height * k).rounded()))
        }

        /// The sizes in pixels of the pictures a page uses, read from the PDF's index alone.
        private static func pictures(on page: CGPDFPage) -> [CGSize] {
            var owner = page.dictionary, resources: CGPDFDictionaryRef?
            for _ in 0..<16 {   // a page may take these from the group of pages it belongs to
                guard let o = owner else { break }
                if CGPDFDictionaryGetDictionary(o, "Resources", &resources) { break }
                var up: CGPDFDictionaryRef?
                owner = CGPDFDictionaryGetDictionary(o, "Parent", &up) ? up : nil
            }
            var out: [CGSize] = []
            func look(_ resources: CGPDFDictionaryRef?, _ depth: Int) {
                var all: CGPDFDictionaryRef?
                guard let resources, CGPDFDictionaryGetDictionary(resources, "XObject", &all), let all else { return }
                CGPDFDictionaryApplyBlock(all, { _, object, _ in
                    var stream: CGPDFStreamRef?, kind: UnsafePointer<CChar>?
                    guard CGPDFObjectGetValue(object, .stream, &stream), let d = stream.flatMap(CGPDFStreamGetDictionary),
                          CGPDFDictionaryGetName(d, "Subtype", &kind), let kind else { return true }
                    if strcmp(kind, "Image") == 0 {
                        var w: CGPDFInteger = 0, h: CGPDFInteger = 0
                        if CGPDFDictionaryGetInteger(d, "Width", &w), CGPDFDictionaryGetInteger(d, "Height", &h), w > 0, h > 0 { out.append(CGSize(width: w, height: h)) }
                    } else if strcmp(kind, "Form") == 0, depth < 3 {
                        var inner: CGPDFDictionaryRef?
                        if CGPDFDictionaryGetDictionary(d, "Resources", &inner) { look(inner, depth + 1) }
                    }
                    return out.count < 500
                }, nil)
            }
            look(resources, 0)
            return out
        }
    }
}

/// What a page is drawn from. Held in memory only.
public enum PageSource: Sendable {
    /// An image file, unpacked.
    case picture(Data)
    case pdf(PDFPages, Int)

    var byteCount: Int { if case .picture(let d) = self { d.count } else { 0 } }

    /// Draws the page at the size `scale` asks for (given the page's size, returns a fraction of it).
    public func decode(scale: (CGSize) -> CGFloat) -> DecodedPage? {
        switch self {
        case .picture(let d): ImageDecoder.decode(d, scale: scale)
        case .pdf(let p, let n): p.draw(n, scale: scale)
        }
    }
    public var size: CGSize? {
        switch self {
        case .picture(let d): ImageDecoder.size(of: d)
        case .pdf(let p, let n): p.size(n)
        }
    }
}
