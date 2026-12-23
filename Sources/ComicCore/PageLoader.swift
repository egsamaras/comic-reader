import Foundation
import ImageIO
import CoreGraphics

/// A page decoded and ready to draw.
public struct DecodedPage: @unchecked Sendable {   // CGImage is immutable
    public let image: CGImage
    /// Size of the original image, not of `image`, which may be smaller.
    public let pageSize: CGSize
    /// The size this was decoded for, as a fraction of the original.
    public let scale: CGFloat
    public var byteCount: Int { image.bytesPerRow * image.height }

    public func jpeg() -> Data? {
        let out = NSMutableData()
        guard let d = CGImageDestinationCreateWithData(out, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(d, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        return CGImageDestinationFinalize(d) ? out as Data : nil
    }
}

public enum ImageDecoder {
    /// Pixel size after applying any rotation stored in the file.
    public static func size(of data: Data) -> CGSize? {
        guard let s = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return size(of: s)
    }

    private static func size(of s: CGImageSource) -> CGSize? {
        guard let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? Double, let h = p[kCGImagePropertyPixelHeight] as? Double, w > 0, h > 0 else { return nil }
        let turned = ((p[kCGImagePropertyOrientation] as? Int) ?? 1) >= 5
        return turned ? CGSize(width: h, height: w) : CGSize(width: w, height: h)
    }

    /// Decodes at the size `scale` asks for (given the page's size, returns a fraction of it).
    public static func decode(_ data: Data, scale: (CGSize) -> CGFloat) -> DecodedPage? {
        guard let s = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary), let size = size(of: s) else { return nil }
        let wanted = min(1, max(scale(size), 0.001))
        let longest = max(1, (max(size.width, size.height) * wanted).rounded(.up))
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,   // decode now, on this thread, not while drawing
            kCGImageSourceThumbnailMaxPixelSize: Int(longest),
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(s, 0, options as CFDictionary) else { return nil }
        return DecodedPage(image: screenReady(image), pageSize: size, scale: wanted)
    }

    /// Print-colour and 16-bit images are converted here so the first draw does not stall.
    private static func screenReady(_ i: CGImage) -> CGImage {
        if i.bitsPerComponent == 8, let m = i.colorSpace?.model, m == .rgb || m == .monochrome { return i }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let c = CGContext(data: nil, width: i.width, height: i.height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return i }
        c.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height))
        return c.makeImage() ?? i
    }
}

public extension Comic {
    /// The first page that can be read, decoded to fit `box` pixels: the picture Finder shows for the comic.
    func cover(fitting box: CGSize) -> DecodedPage? {
        for n in pages.indices.prefix(3) {
            if let d = try? data(forPage: n), let p = ImageDecoder.decode(d, scale: { min(box.width / $0.width, box.height / $0.height) }) { return p }
        }
        return nil
    }
}

/// Keeps the current page and its neighbours decoded, and nothing much else.
///
/// Call `focus` whenever the page, window or zoom changes. Work for pages no longer wanted never starts.
public final class PageLoader: @unchecked Sendable {
    public struct Display: Equatable, Sendable {
        public var viewSize: CGSize, backing: CGFloat, mode: FitMode, zoom: CGFloat
        /// Extra sharpness for the current page, used by the loupe.
        public var boost: CGFloat
        /// Set in panel mode: the panels of each current page, leaving out pages whose panels are not known.
        public var panels: [Int: [CGRect]]?
        public init(viewSize: CGSize, backing: CGFloat, mode: FitMode, zoom: CGFloat, boost: CGFloat = 1, panels: [Int: [CGRect]]? = nil) {
            self.panels = panels
            self.viewSize = viewSize; self.backing = backing; self.mode = mode; self.zoom = zoom; self.boost = boost
        }
        /// How much of a page's full size is needed to draw it sharply where it sits on its sheet.
        func scale(for size: CGSize, page: Int, on sheet: Sheet, current: Bool) -> CGFloat {
            let size = sheet.rotation.apply(size), canvas = sheet.isPair ? sheet.canvas ?? size : size, part = sheet.part(page)
            let enlarged = canvas.width * part.width / size.width   // a page shorter than its partner is drawn at the same height
            var v = Viewport(viewSize: viewSize, backing: backing, pageSize: canvas, mode: panels == nil ? mode : .page, zoom: panels == nil || current ? zoom : 1)
            guard let panels else { return v.pixelScale * enlarged }
            func needed(_ r: CGRect) -> CGFloat { v.setFocus(sheet.place(r, on: page), zoom: current ? zoom : 1); return v.pixelScale * enlarged }
            // One decode serves every panel of the page, so stepping never waits for a sharper picture.
            guard current, let known = panels[page], !known.isEmpty else { return needed(Sheet.whole) * 3 }
            return known.map(needed).max()!
        }
    }

    public struct Limits: Sendable {
        /// Decoded pages kept beyond the ones needed right now.
        public var decodedBytes = 160 << 20
        /// Packed image files kept so zooming in does not unpack the page again.
        public var packedBytes = 64 << 20
        /// Neighbours are never decoded above this; they sharpen when they become current.
        public var neighbourPixels: CGFloat = 12_000_000
        public var reach = 2
        public init() {}
    }

    private let comic: Comic
    private let limits: Limits
    private let onReady: @Sendable (Int) -> Void
    private let queue = DispatchQueue(label: "pages", qos: .userInitiated, attributes: .concurrent)
    private let lock = NSLock()

    // Everything below is guarded by `lock`.
    private var display = Display(viewSize: .zero, backing: 2, mode: .page, zoom: 1)
    private var current = Sheet(0)
    private var sheets: [Int: Sheet] = [:]
    private var wanted: [Int] = []
    private var pages: [Int: DecodedPage] = [:]
    private var failed: Set<Int> = []
    private var working: Set<Int> = []
    private var packed: [(page: Int, data: Data)] = []
    private var stopped = false
    private var peak = 0

    public init(comic: Comic, limits: Limits = Limits(), onReady: @escaping @Sendable (Int) -> Void) {
        self.comic = comic; self.limits = limits; self.onReady = onReady
    }

    /// Single pages, one after another.
    public func focus(on page: Int, forward: Bool, display: Display) {
        let ahead = (1...limits.reach).map { page + $0 }, behind = (1...limits.reach).map { page - $0 }
        focus(on: Sheet(page), nearby: (forward ? ahead + behind : behind + ahead).map { Sheet($0) }, display: display)
    }

    /// `nearby` is what to get ready next, most wanted first.
    public func focus(on sheet: Sheet, nearby: [Sheet], display: Display) {
        lock.withLock {
            current = sheet; self.display = display
            sheets = [:]; wanted = []
            for s in [sheet] + nearby { for n in s.pages where comic.pages.indices.contains(n) && sheets[n] == nil { sheets[n] = s; wanted.append(n) } }
            trim()
        }
        pump()
    }

    public func page(_ n: Int) -> DecodedPage? { lock.withLock { pages[n] } }
    public func hasFailed(_ n: Int) -> Bool { lock.withLock { failed.contains(n) } }
    /// The page's image file if it is still at hand, and whether it is being read right now.
    func packedData(_ n: Int) -> (data: Data?, busy: Bool) { lock.withLock { (packed.first { $0.page == n }?.data, working.contains(n)) } }
    public func stop() { lock.withLock { stopped = true; wanted = []; pages = [:]; packed = [] } }

    /// For tests and diagnostics.
    public var usage: (pages: [Int], decodedBytes: Int, packedBytes: Int, peakDecodedBytes: Int, busy: Bool) {
        lock.withLock { (pages.keys.sorted(), pages.values.reduce(0) { $0 + $1.byteCount }, packed.reduce(0) { $0 + $1.data.count }, peak, !working.isEmpty) }
    }

    private func target(_ n: Int, _ size: CGSize) -> CGFloat {
        let sheet = sheets[n] ?? Sheet(n)
        if current.pages.contains(n) { return min(1, display.scale(for: size, page: n, on: sheet, current: true) * display.boost) }
        return min(1, display.scale(for: size, page: n, on: sheet, current: false), (limits.neighbourPixels / (size.width * size.height)).squareRoot())
    }

    private func needsWork(_ n: Int) -> Bool {
        if failed.contains(n) || working.contains(n) { return false }
        guard let p = pages[n] else { return true }
        return p.scale < target(n, p.pageSize) * 0.98
    }

    private func pump() {
        let start: [Int] = lock.withLock {
            guard !stopped, display.viewSize.width > 0 else { return [] }
            var out: [Int] = []
            for n in wanted where needsWork(n) {
                // The current page always gets a slot, however busy preloading is.
                guard working.count < (current.pages.contains(n) ? 6 : 3) else { continue }
                working.insert(n); out.append(n)
            }
            return out
        }
        for n in start { queue.async(qos: lock.withLock({ current.pages.contains(n) }) ? .userInteractive : .userInitiated) { [weak self] in self?.load(n) } }
    }

    private func load(_ n: Int) {
        let (still, kept) = lock.withLock { (wanted.contains(n), packed.first { $0.page == n }?.data) }
        var result: DecodedPage?
        if still {
            autoreleasepool {
                if let data = kept ?? (try? comic.data(forPage: n)) {
                    if kept == nil { lock.withLock { keepPacked(n, data) } }
                    result = ImageDecoder.decode(data) { size in self.lock.withLock { self.target(n, size) } }
                }
            }
        }
        lock.withLock {
            working.remove(n)
            guard !stopped, still else { return }
            if let result { pages[n] = result } else if pages[n] == nil { failed.insert(n) }
            trim()
            peak = max(peak, pages.values.reduce(0) { $0 + $1.byteCount })
        }
        if still { onReady(n) }
        pump()
    }

    private func keepPacked(_ n: Int, _ data: Data) {
        guard !stopped else { return }
        packed.append((n, data))
        var total = packed.reduce(0) { $0 + $1.data.count }
        while total > limits.packedBytes, packed.count > 1 { total -= packed.removeFirst().data.count }
    }

    /// Drops the pages furthest from the current one until within the limit. Wanted pages always stay.
    private func trim() {
        var total = pages.values.reduce(0) { $0 + $1.byteCount }
        // A page zoomed far in is only worth its size while it is current.
        for (n, p) in pages where !current.pages.contains(n) && CGFloat(p.image.width * p.image.height) > limits.neighbourPixels * 1.1 {
            total -= p.byteCount; pages[n] = nil
        }
        for n in pages.keys.filter({ !wanted.contains($0) }).sorted(by: { abs($0 - current.pages[0]) > abs($1 - current.pages[0]) }) where total > limits.decodedBytes {
            total -= pages.removeValue(forKey: n)?.byteCount ?? 0
        }
    }
}

/// Small pictures for the page strip, made only for the ones on screen.
public final class ThumbnailLoader: @unchecked Sendable {
    public static let height = 220
    private let comic: Comic
    private let cache = NSCache<NSNumber, CGImage>()
    private let queue: OperationQueue = {
        let q = OperationQueue()
        q.maxConcurrentOperationCount = 3
        q.qualityOfService = .utility
        return q
    }()

    public init(comic: Comic) {
        self.comic = comic
        cache.totalCostLimit = 48 << 20
    }

    public func cached(_ n: Int) -> CGImage? { cache.object(forKey: n as NSNumber) }

    public func thumbnail(_ n: Int) async -> CGImage? {
        if let hit = cached(n) { return hit }
        let op = BlockOperation()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (done: CheckedContinuation<CGImage?, Never>) in
                op.addExecutionBlock { [self, unowned op] in
                    if op.isCancelled { return }
                    autoreleasepool {
                        guard let data = try? comic.data(forPage: n),
                              let d = ImageDecoder.decode(data, scale: { CGFloat(Self.height) / $0.height }) else { return }
                        cache.setObject(d.image, forKey: n as NSNumber, cost: d.byteCount)
                    }
                }
                op.completionBlock = { [self] in done.resume(returning: cache.object(forKey: n as NSNumber)) }
                queue.addOperation(op)
            }
        } onCancel: { op.cancel() }
    }

    public func stop() { queue.cancelAllOperations() }
}
