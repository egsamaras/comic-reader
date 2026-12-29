import Foundation
import CoreGraphics

/// Where the reader is on a page in panel mode.
public enum PanelStep: Equatable, Sendable {
    case whole, panel(Int)
    public var index: Int? { if case .panel(let i) = self { i } else { nil } }
}

/// The order of steps on one page. A page without panels is always one whole-page step, so nothing is skipped.
public enum PanelWalk {
    public static func sequence(panels: Int, wholeFirst: Bool) -> [PanelStep] {
        panels == 0 ? [.whole] : (wholeFirst ? [.whole] : []) + (0..<panels).map { .panel($0) }
    }

    /// The step after (`by` 1) or before (`by` -1), or nil when it is time to turn the page.
    public static func move(from step: PanelStep, by: Int, panels: Int, wholeFirst: Bool) -> PanelStep? {
        let all = sequence(panels: panels, wholeFirst: wholeFirst)
        // The whole page can be showing without being a step, when panels were found after the page was turned to.
        let i = all.firstIndex(of: step) ?? (step == .whole ? -1 : all.count - 1)
        return all.indices.contains(i + by) ? all[i + by] : nil
    }
}

/// Panels found in one comic. Can be thrown away and worked out again.
public struct PanelCache: Codable, Equatable, Sendable {
    /// What found them. Results from another version are ignored.
    public var detector: String
    public var pages: [String: PanelResult] = [:]
    public init(detector: String) { self.detector = detector }
}

/// Panels the reader drew or changed, by page. An empty list means "show the whole page". Kept apart from the cache because they cannot be worked out again.
public struct PanelCorrections: Codable, Equatable, Sendable {
    public var lastKnownName: String
    public var pages: [String: [CGRect]] = [:]
    /// The pages corrected while the comic was being read right to left. Missing in older files.
    public var rightToLeft: Set<String>?
    public init(lastKnownName: String) { self.lastKnownName = lastKnownName }
}

/// The files kept for each comic beside its progress.
public struct PanelStores: Sendable {
    public let found: RecordStore<PanelCache>, corrected: RecordStore<PanelCorrections>, sizes: RecordStore<PageSizes>
    public init(folder: URL = ProgressStore.defaultFolder, onFailure: (@Sendable (Error) -> Void)? = nil) {
        found = RecordStore(folder: folder.appendingPathComponent("panels", isDirectory: true))
        sizes = RecordStore(folder: folder.appendingPathComponent("sizes", isDirectory: true))
        corrected = RecordStore(folder: folder.appendingPathComponent("corrections", isDirectory: true), onFailure: onFailure)
    }
    public func flush() { corrected.flush(); found.flush(); sizes.flush() }
}

/// Finds panels in the background for the page being read and the next few, one page at a time.
/// Always looks at the page as it is in the file. Turning a comic on screen turns the picture, not the order it is read in.
public final class PanelFinder: @unchecked Sendable {
    public typealias Detect = @Sendable (CGImage) throws -> PanelResult
    /// Change this whenever detection would give different answers, so old ones are not reused.
    public static let version = "rfdetr-medium-576 cleanup-7 closeup-1"
    static let ahead = 3
    /// Detection always sees a page at this size, whatever the window is, so the answer never depends on the window.
    static let longest: CGFloat = 1600

    private let comic: Comic
    private let loader: PageLoader?
    private let stores: PanelStores
    private let detect: Detect
    private let onReady: @Sendable (Int) -> Void
    private let queue = DispatchQueue(label: "panels", qos: .utility)
    private let lock = NSLock()

    // Everything below is guarded by `lock`.
    private var cache: PanelCache
    private var corrections: PanelCorrections
    private var failed: [Int: String] = [:]
    private var wanted: [Int] = []
    private var busy = false, stopped = false
    private var backwards = false

    /// Which way the comic is read. Only the order of the panels depends on it, so nothing has to be found again.
    public var rightToLeft: Bool { get { lock.withLock { backwards } } set { lock.withLock { backwards = newValue } } }

    /// Reads the comic's two small files, so make this off the main thread.
    public init(comic: Comic, loader: PageLoader?, stores: PanelStores, detect: @escaping Detect, onReady: @escaping @Sendable (Int) -> Void) {
        self.comic = comic; self.loader = loader; self.stores = stores;  self.detect = detect; self.onReady = onReady
        let saved = stores.found.load(comic.key)
        cache = saved?.detector == Self.version ? saved! : PanelCache(detector: Self.version)
        corrections = stores.corrected.load(comic.key) ?? PanelCorrections(lastKnownName: comic.url.lastPathComponent)
    }

    public func focus(on page: Int, forward: Bool) {
        lock.withLock {
            let next = forward ? (1...Self.ahead).map { page + $0 } + [page - 1] : (1...Self.ahead).map { page - $0 } + [page + 1]
            wanted = ([page] + next).filter { comic.pages.indices.contains($0) }
        }
        pump()
    }
    /// Stops looking further ahead, for when panel mode is turned off.
    public func rest() { lock.withLock { wanted = [] } }
    public func stop() { lock.withLock { stopped = true; wanted = [] } }

    /// The steps for a page, or nil while they are not known yet. Corrections always win.
    public func steps(_ n: Int) -> [CGRect]? {
        lock.withLock { corrected(n) ?? found(n)?.steps ?? (failed[n] != nil ? [] : nil) }
    }
    /// The halves to read a page in when it has no panels. Nil for the cover, for a page best seen whole, or that the reader chose to see whole.
    public func closeUps(_ n: Int) -> (parts: [CGRect], shape: CGSize)? {
        lock.withLock {
            guard n > 0, corrections.pages[comic.pages[n].id] == nil, let r = cache.pages[comic.pages[n].id], r.steps.isEmpty, let parts = r.closeUps, !parts.isEmpty, let shape = r.shape else { return nil }
            return (parts, shape)
        }
    }
    public func detected(_ n: Int) -> PanelResult? {
        lock.withLock { found(n) ?? failed[n].map { PanelResult(panels: [], confident: false, note: $0) } }
    }
    public func correction(_ n: Int) -> [CGRect]? { lock.withLock { corrected(n) } }

    /// The cache holds panels in left-to-right order.
    private func found(_ n: Int) -> PanelResult? {
        var r = cache.pages[comic.pages[n].id]
        if backwards, let p = r?.panels { r!.panels = PanelOrder.sort(p, rightToLeft: true) }
        return r
    }
    /// An order the reader chose is kept. One that only followed the reading direction still does when that is changed.
    private func corrected(_ n: Int) -> [CGRect]? {
        let id = comic.pages[n].id
        guard let p = corrections.pages[id] else { return nil }
        let then = corrections.rightToLeft?.contains(id) == true
        return then != backwards && p == PanelOrder.sort(p, rightToLeft: then) ? PanelOrder.sort(p, rightToLeft: backwards) : p
    }

    /// Saves a correction, or with nil goes back to what was detected.
    public func correct(_ n: Int, _ panels: [CGRect]?) {
        let all = lock.withLock {
            let id = comic.pages[n].id
            corrections.pages[id] = panels
            var turned = corrections.rightToLeft ?? []
            if panels != nil, backwards { turned.insert(id) } else { turned.remove(id) }
            corrections.rightToLeft = turned.isEmpty ? nil : turned
            corrections.lastKnownName = comic.url.lastPathComponent
            return corrections
        }
        stores.corrected.save(all, for: comic.key)
        if panels == nil { pump() }
    }

    /// Looks for the next page to work on. Also called when a page has been read, whose file can then be shared.
    public func pump() {
        let next: (Int, PageSource?)? = lock.withLock {
            guard !stopped, !busy else { return nil }
            for n in wanted where cache.pages[comic.pages[n].id] == nil && failed[n] == nil {
                let packed = loader?.packedSource(n)
                if packed?.source == nil, packed?.busy == true { continue }   // the page is being read for display; use that copy once it is here
                busy = true
                return (n, packed?.source)
            }
            return nil
        }
        guard let (n, packed) = next else { return }
        let isCurrent = lock.withLock { wanted.first == n }
        queue.async(qos: isCurrent ? .userInitiated : .utility, flags: .enforceQoS) { [weak self] in self?.look(at: n, packed) }
    }

    private func look(at n: Int, _ packed: PageSource?) {
        let result = Result {
            try autoreleasepool {
                guard let page = try (packed ?? comic.source(ofPage: n)).decode(scale: { Self.longest / max($0.width, $0.height) }) else { throw ComicError.damaged("not a picture") }
                return try detect(page.image)
            }
        }
        let save: PanelCache? = lock.withLock {
            busy = false
            switch result {
            case .success(let r): cache.pages[comic.pages[n].id] = r; return cache
            case .failure(let e): failed[n] = e.localizedDescription; return nil   // tried again next time the comic is opened
            }
        }
        if let save { stores.found.save(save, for: comic.key) }
        if !lock.withLock({ stopped }) { onReady(n) }
        pump()
    }
}
